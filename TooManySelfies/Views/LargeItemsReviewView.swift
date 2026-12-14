import AVKit
import Photos
import SwiftUI

/// Steps through the biggest photos and videos, largest first.
struct LargeItemsReviewView: View {
    /// Opened from a list row: review just this item, then go back.
    /// nil (Review Many): step through every large item, largest first.
    var startID: String? = nil
    @Environment(AppModel.self) private var model
    @State private var queue: [String] = []
    @State private var position = 0
    /// Items decided here, latest last, with what each decision changed.
    @State private var history: [(id: String, undo: AppModel.ReviewUndo)] = []
    @State private var loaded = false
    @State private var place: String?

    /// The next item in the queue that still exists (one may have been deleted elsewhere).
    private var currentID: String? { queue.dropFirst(position).first { model.asset($0) != nil } }

    var body: some View {
        Group {
            if let id = currentID, let asset = model.asset(id) {
                VStack(spacing: 0) {
                    details(id: id, asset: asset)
                    if asset.mediaType == .video {
                        VideoPreview(asset: asset)
                            .id(id)
                            .frame(maxHeight: .infinity)
                    } else {
                        ZoomablePhoto(asset: asset)
                            .frame(maxHeight: .infinity)
                    }
                    // Laid out like the similar review's Keep All / Keep N & Next bar.
                    // Nothing is deleted here: "Mark" only adds it to the Review & Delete list.
                    HStack(spacing: 12) {
                        Button("Keep") { decide(id, delete: false) }
                            .buttonStyle(.action(.quiet))
                        Button {
                            decide(id, delete: true)
                        } label: {
                            Text("Mark For Deletion").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.action(.destructive))
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                }
            } else if loaded {
                AllDone {
                    if model.cartCount > 0 {
                        NavigationLink(value: Route.checkout) {
                            Text("Review & Delete \(Format.plural(model.cartCount, "item"))")
                        }
                        .buttonStyle(.action(.destructive))
                    }
                }
            } else {
                // Must always have content: `.onAppear` on a `Group` is applied to its
                // children, so with nothing inside it would never fire and the queue
                // would never load.
                ProgressView()
            }
        }
        .navigationTitle("Large Items")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                // Only once there's a decision to undo, and not on the all-done screen.
                if !history.isEmpty, currentID != nil {
                    Button("Undo", systemImage: "arrow.uturn.backward") { undo() }
                }
            }
            CartToolbarItem()
        }
        .onAppear {
            guard !loaded else { return }
            // Opened from a list row: just that item, then back. Review Many: the whole queue,
            // or with nothing over the size cutoff, everything under it, as though there were none.
            if let startID {
                queue = [startID]
            } else {
                let large = model.largeQueue()
                queue = large.isEmpty ? model.belowCutoffLargeItems() : large
            }
            loaded = true
        }
    }

    /// Size, then place, day and time (as on the Similar Photos timeline), then what it is.
    private func details(id: String, asset: PHAsset) -> some View {
        var parts: [String] = []
        if let date = asset.creationDate {
            let zone = CaptureTime.shared.zone(for: asset)
            parts.append(date.formatted(.dateTime.weekday(.wide).day().month(.wide).year(), in: zone))
            parts.append(date.formatted(date: .omitted, time: .shortened, in: zone))
        }
        let kind = asset.mediaType == .video
            ? "Video · \(Format.duration(asset.duration))"
            : "\(asset.pixelWidth)×\(asset.pixelHeight)"
        return VStack(spacing: 2) {
            Text(Format.bytes(model.size(id), estimated: model.isSizeEstimated(id)))
                .font(.title2.bold())
                .monospacedDigit()
            if model.info(id)?.isShared == true {
                Label("Shared Library: deleting removes it for everyone", systemImage: "person.2")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            // Space is always reserved, so the layout doesn't jump when the name arrives.
            Label(place ?? " ", systemImage: "mappin.and.ellipse")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .opacity(place == nil ? 0 : 1)
                .animation(.easeOut(duration: 0.2), value: place)
            Text(parts.joined(separator: " · "))
                .font(.caption.weight(.semibold))
            Text(kind)
                .font(.caption)
                .foregroundStyle(.secondary)
            // A kept item is opened on its own from the list, so there's no position to show.
            Text(model.state.reviewed[[id]] == .large && model.isKept(id)
                 ? "Kept earlier"
                 : "Item \((queue.firstIndex(of: id) ?? position) + 1) of \(queue.count)")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .monospacedDigit()
        }
        .padding(.vertical, 8)
        .task(id: id) {
            place = nil
            place = await PlaceNames.shared.name(for: [asset])
            await CaptureTime.shared.load([asset])
        }
    }

    private func decide(_ id: String, delete: Bool) {
        let undo = model.markLarge(id, delete: delete)
        if startID != nil {
            _ = model.path.popLast()
            return
        }
        history.append((id: id, undo: undo))
        position = (queue.firstIndex(of: id) ?? position) + 1
    }

    private func undo() {
        guard let last = history.popLast() else { return }
        model.undoReview(last.undo)
        position = queue.firstIndex(of: last.id) ?? max(0, position - 1)
    }
}

/// Every item, largest first, before stepping through the big ones one at a time.
/// Those under the size cutoff follow below a marker; Review Many leaves them out, unless
/// they're all that's left.
struct LargeItemsListView: View {
    @Environment(AppModel.self) private var model
    @State private var items: [String] = []
    @State private var smaller: [String] = []
    @State private var kept: [String] = []

    var body: some View {
        List {
            if !kept.isEmpty {
                CollapsibleSection(title: "Kept", count: kept.count) {
                    ForEach(kept, id: \.self) { id in
                        row(id)
                            .swipeActions {
                                Button("Review Again") { model.unreview([id]) }
                                    .tint(.orange)
                            }
                    }
                }
            }
            if !items.isEmpty {
                ListMarker(title: "For Review", count: items.count)
                ForEach(items, id: \.self) { row($0) }
            }
            if !smaller.isEmpty {
                ListMarker(
                    title: "Below size cutoff",
                    count: smaller.count,
                    detail: "Smaller than \(Format.bytes(model.state.largeMinBytes))."
                )
                ForEach(smaller, id: \.self) { row($0) }
            }
        }
        .listStyle(.plain)
        .overlay {
            if items.isEmpty && smaller.isEmpty && kept.isEmpty {
                ContentUnavailableView("Nothing for review", systemImage: "externaldrive")
            }
        }
        // Pinned below the list, so it stays put while scrolling.
        .safeAreaInset(edge: .bottom) {
            NavigationLink(value: Route.large(start: nil)) {
                Text("Review Many").frame(maxWidth: .infinity)
            }
            .buttonStyle(.action)
            // With nothing over the size cutoff, it runs on the smaller items.
            .disabled(items.isEmpty && smaller.isEmpty)
            .padding()
            .background(.bar)
        }
        .navigationTitle("Large Items")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            CartToolbarItem()
        }
        // Between them these change whenever an item is kept, marked for deletion or undone,
        // the size cutoff moves, or the library changes.
        .onAppear(perform: reload)
        .onChange(of: model.largeCount, reload)
        .onChange(of: model.keptLargeCount, reload)
        .onChange(of: model.cartCount, reload)
        .onChange(of: model.state.largeMinBytes, reload)
    }

    private func reload() {
        items = model.largeQueue()
        smaller = model.belowCutoffLargeItems()
        kept = model.keptLargeItems()
    }

    private func row(_ id: String) -> some View {
        let info = model.info(id)
        var parts: [String] = []
        if let info {
            if info.date != .distantPast {
                parts.append(info.date.formatted(date: .abbreviated, time: .omitted, in: CaptureTime.shared.zone(for: model.asset(id))))
            }
            parts.append(info.isVideo ? "Video · \(Format.duration(info.duration))" : "\(info.pixelWidth)×\(info.pixelHeight)")
        }
        return NavigationLink(value: Route.large(start: id)) {
            HStack(spacing: 12) {
                AssetThumbnail(asset: model.asset(id), size: 56)
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(alignment: .bottomLeading) {
                        if info?.isVideo == true {
                            Image(systemName: "video.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(.white)
                                .shadow(radius: 1)
                                .padding(4)
                        }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(Format.bytes(model.size(id), estimated: model.isSizeEstimated(id)))
                        .font(.headline)
                        .monospacedDigit()
                    Text(parts.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if info?.isShared == true {
                        Label("Shared Library", systemImage: "person.2")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
        .task(id: id) {
            if let asset = model.asset(id) { await CaptureTime.shared.load([asset]) }
        }
    }
}

/// A video with a filmstrip timeline under it: drag along the strip to scrub.
/// A video on the device loads straight away; one only in iCloud waits for a tap,
/// so mobile data is never used without asking.
struct VideoPreview: View {
    let asset: PHAsset
    /// In a pager: whether this is the page on screen. Playback pauses when it isn't.
    var isCurrent = true
    @State private var video = VideoScrubber()
    /// The player layer has a frame to show. Until then it's black, so the still stays on top.
    @State private var frameReady = false

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                // Photos' still of the video, kept on the device even when the video is only in
                // iCloud: shown until the player has a frame of its own, so it's never black.
                if video.player == nil || !frameReady {
                    ZoomablePhoto(asset: asset)
                        .allowsHitTesting(false)
                }
                if let player = video.player {
                    PlayerLayerView(player: player) { frameReady = $0 }
                        .opacity(frameReady ? 1 : 0)
                        .contentShape(Rectangle())
                        .onTapGesture { video.togglePlay() }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityLabel(video.isPlaying ? "Pause video" : "Play video")
                    if !video.isPlaying {
                        playIcon.allowsHitTesting(false)
                    }
                } else {
                    Button {
                        Task { await video.load(asset, allowNetwork: true) }
                    } label: {
                        if video.loading {
                            ProgressView().controlSize(.large).tint(.white)
                        } else {
                            VStack(spacing: 6) {
                                playIcon
                                if video.needsDownload {
                                    Label("Download from iCloud", systemImage: "icloud.and.arrow.down")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .shadow(radius: 3)
                                }
                            }
                        }
                    }
                    .accessibilityLabel(video.needsDownload ? "Download and play video" : "Play video")
                }
            }
            .frame(maxHeight: .infinity)

            VideoTimeline(video: video)
                .padding(.horizontal)
                // Clear of the Keep / Mark bar below; the playhead overhangs the strip by 4pt.
                .padding(.bottom, 12)
        }
        .task(id: asset.localIdentifier) {
            await video.load(asset, allowNetwork: false)
        }
        .onDisappear { video.pause() }
        .onChange(of: isCurrent) { _, current in
            if !current { video.pause() }
        }
    }

    private var playIcon: some View {
        Image(systemName: "play.circle.fill")
            .font(.system(size: 64))
            .foregroundStyle(.white)
            .shadow(radius: 4)
    }
}

/// Plays a video and scrubs it, and makes the frames for its timeline.
@MainActor
@Observable
final class VideoScrubber {
    static let frameCount = 12

    private(set) var player: AVPlayer?
    private(set) var loading = false
    /// True once a local-only load found the video is only in iCloud.
    private(set) var needsDownload = false
    private(set) var isPlaying = false
    private(set) var time: Double = 0
    private(set) var duration: Double = 0
    /// Evenly spaced along the video; nil until made.
    private(set) var frames: [CGImage?] = Array(repeating: nil, count: frameCount)

    /// Removes the player's observers; kept outside the actor so deinit can call it.
    @ObservationIgnored nonisolated(unsafe) private var cleanup: (() -> Void)?
    @ObservationIgnored private var scrubbing = false
    @ObservationIgnored private var resumeAfterScrub = false
    @ObservationIgnored private var seeking = false
    @ObservationIgnored private var pendingSeek: CMTime?

    deinit { cleanup?() }

    func load(_ asset: PHAsset, allowNetwork: Bool) async {
        guard player == nil, !loading else { return }
        duration = asset.duration
        loading = true
        let item = await ImageLoader.playerItem(for: asset, allowNetwork: allowNetwork)
        loading = false
        guard let item, player == nil else {
            if !allowNetwork { needsDownload = true }
            return
        }
        needsDownload = false
        let player = AVPlayer(playerItem: item)
        let timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 30), queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, !self.scrubbing, !self.seeking else { return }
                self.time = time.seconds
            }
        }
        let endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.isPlaying = false }
        }
        cleanup = {
            player.removeTimeObserver(timeObserver)
            NotificationCenter.default.removeObserver(endObserver)
        }
        self.player = player
        // A tap to download means "play it".
        if allowNetwork { play() }
        await makeFrames(item.asset)
    }

    func togglePlay() {
        if isPlaying { pause() } else { play() }
    }

    func play() {
        guard let player else { return }
        if duration > 0, time >= duration - 0.1 {
            time = 0
            player.seek(to: .zero)
        }
        player.play()
        isPlaying = true
    }

    func pause() {
        player?.pause()
        isPlaying = false
    }

    // MARK: Scrubbing

    func scrub(to seconds: Double) {
        guard player != nil else { return }
        if !scrubbing {
            scrubbing = true
            resumeAfterScrub = isPlaying
            pause()
        }
        time = min(max(seconds, 0), duration)
        pendingSeek = CMTime(seconds: time, preferredTimescale: 600)
        seekIfIdle()
    }

    func endScrub() {
        guard scrubbing else { return }
        scrubbing = false
        if resumeAfterScrub { play() }
    }

    /// Exact seeks, one at a time: while one is in flight, only the latest target is kept.
    private func seekIfIdle() {
        guard !seeking, let target = pendingSeek, let player else { return }
        pendingSeek = nil
        seeking = true
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                self?.seeking = false
                self?.seekIfIdle()
            }
        }
    }

    // MARK: Frames

    private func makeFrames(_ avAsset: AVAsset) async {
        var length = duration
        if length <= 0, let loaded = try? await avAsset.load(.duration) { length = loaded.seconds }
        guard length > 0 else { return }
        if duration <= 0 { duration = length }

        let generator = AVAssetImageGenerator(asset: avAsset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 160, height: 160)
        let n = Self.frameCount
        let times = (0..<n).map {
            CMTime(seconds: length * (Double($0) + 0.5) / Double(n), preferredTimescale: 600)
        }
        for await result in generator.images(for: times) {
            if Task.isCancelled {
                generator.cancelAllCGImageGeneration()
                return
            }
            if let i = times.firstIndex(of: result.requestedTime), let image = try? result.image {
                frames[i] = image
            }
        }
    }
}

/// A filmstrip of the video with a playhead. Drag (or tap) anywhere on it to seek.
private struct VideoTimeline: View {
    let video: VideoScrubber

    var body: some View {
        let duration = video.duration
        let fraction = duration > 0 ? min(max(video.time / duration, 0), 1) : 0

        VStack(spacing: 4) {
            HStack {
                Text(Format.duration(video.time))
                Spacer()
                Text("−" + Format.duration(max(0, duration - video.time)))
            }
            .font(.caption2)
            .monospacedDigit()
            .foregroundStyle(.secondary)

            GeometryReader { geo in
                let width = geo.size.width
                let frameWidth = width / CGFloat(VideoScrubber.frameCount)
                HStack(spacing: 0) {
                    ForEach(video.frames.indices, id: \.self) { i in
                        Group {
                            if let frame = video.frames[i] {
                                Image(decorative: frame, scale: 1)
                                    .resizable()
                                    .scaledToFill()
                            } else {
                                Color(uiColor: .secondarySystemFill)
                            }
                        }
                        .frame(width: frameWidth, height: geo.size.height)
                        .clipped()
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(.white)
                        .frame(width: 4, height: geo.size.height + 8)
                        .shadow(color: .black.opacity(0.5), radius: 2)
                        .offset(x: fraction * (width - 4))
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let f = Double(min(max(value.location.x / max(width, 1), 0), 1))
                            video.scrub(to: f * duration)
                        }
                        .onEnded { _ in video.endScrub() }
                )
            }
            .frame(height: 44)
        }
        .opacity(video.player == nil ? 0.5 : 1)
        .disabled(video.player == nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Video timeline")
        .accessibilityValue("\(Format.duration(video.time)) of \(Format.duration(duration))")
        .accessibilityAdjustableAction { direction in
            let step = max(1, duration / 20)
            video.scrub(to: video.time + (direction == .increment ? step : -step))
            video.endScrub()
        }
    }
}

/// An AVPlayer's picture with no system controls (the timeline does that job).
private struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    /// Called when the layer gets (or loses) a frame to show: until then it's black.
    var onReadyForDisplay: (Bool) -> Void = { _ in }

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        var readyObservation: NSKeyValueObservation?
    }

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        let report = onReadyForDisplay
        view.readyObservation = view.playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { layer, _ in
            let ready = layer.isReadyForDisplay
            DispatchQueue.main.async { report(ready) }
        }
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        view.playerLayer.player = player
    }
}
