import AVKit
import Photos
import SwiftUI

/// Steps through the biggest photos and videos, largest first.
struct LargeItemsReviewView: View {
    /// The item to show first; the rest follow largest first, wrapping round.
    var startID: String? = nil
    @Environment(AppModel.self) private var model
    @State private var queue: [String] = []
    @State private var position = 0
    @State private var history: [String] = []
    @State private var loaded = false
    @State private var place: String?
    /// An already-decided item opened to reconsider; deciding it goes back.
    @State private var revisiting: String?

    private var currentID: String? { position < queue.count ? queue[position] : nil }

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
                    HStack(spacing: 12) {
                        Button {
                            decide(id, delete: false)
                        } label: {
                            Text("Keep & \(then(id))").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        Button {
                            decide(id, delete: true)
                        } label: {
                            Text("Mark & \(then(id))").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                    }
                    .controlSize(.large)
                    .padding()
                }
            } else if loaded {
                ContentUnavailableView {
                    Label("That's everything", systemImage: "checkmark.circle")
                } description: {
                    Text("You've been through all your large items.")
                } actions: {
                    if model.cartCount > 0 {
                        NavigationLink(value: Route.checkout) {
                            Text("Review & Delete \(Format.plural(model.cartCount, "item"))")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                    }
                }
            } else {
                // Must always have content: `.onAppear` on a `Group` is applied to its
                // children, so with nothing inside it would never fire and the queue
                // would never load.
                ProgressView()
            }
        }
        .navigationTitle("Large items")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Undo", systemImage: "arrow.uturn.backward") { undo() }
                    .disabled(history.isEmpty)
            }
            CartToolbarItem()
        }
        .onAppear {
            guard !loaded else { return }
            let all = model.largeQueue()
            if let startID, let i = all.firstIndex(of: startID) {
                queue = Array(all[i...] + all[..<i])
            } else if let startID, model.state.keptLarge.contains(startID) || model.isInCart(startID) {
                // A kept item (from the list) or one in the cart (from checkout): show it
                // first so it can be reconsidered; deciding it goes back.
                queue = [startID] + all
                revisiting = startID
            } else {
                queue = all
            }
            loaded = true
        }
    }

    /// Size, then place, day and time (as on the Similar photos timeline), then what it is.
    private func details(id: String, asset: PHAsset) -> some View {
        var parts: [String] = []
        if let date = asset.creationDate {
            parts.append(date.formatted(.dateTime.weekday(.wide).day().month(.wide).year()))
            parts.append(date.formatted(date: .omitted, time: .shortened))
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
            Text("Item \(position + 1) of \(queue.count)")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .monospacedDigit()
        }
        .padding(.vertical, 8)
        .task(id: id) {
            place = nil
            place = await PlaceNames.shared.name(for: [asset])
        }
    }

    /// An item opened to reconsider goes back afterwards, so "Done" instead of "Next".
    /// ("Mark" as in the similar review: it's only marked for the Review & Delete list.)
    private func then(_ id: String) -> String { id == revisiting ? "Done" : "Next" }

    private func decide(_ id: String, delete: Bool) {
        model.markLarge(id, delete: delete)
        if id == revisiting {
            _ = model.path.popLast()
            return
        }
        history.append(id)
        position += 1
    }

    private func undo() {
        guard let last = history.popLast() else { return }
        model.undoLarge(last)
        position = max(0, position - 1)
    }
}

/// Every item over 50 MB, largest first, before stepping through them one at a time.
struct LargeItemsListView: View {
    @Environment(AppModel.self) private var model
    @State private var items: [String] = []
    @State private var kept: [String] = []

    var body: some View {
        List {
            if !kept.isEmpty {
                CollapsibleSection(title: "Kept", count: kept.count) {
                    ForEach(kept, id: \.self) { id in
                        row(id)
                            .swipeActions {
                                Button("Review Again") { model.undoLarge(id) }
                                    .tint(.orange)
                            }
                    }
                }
            }
            if kept.isEmpty {
                ForEach(items, id: \.self) { row($0) }
            } else {
                Section("To review") {
                    ForEach(items, id: \.self) { row($0) }
                }
            }
        }
        .listStyle(.plain)
        .overlay {
            if items.isEmpty && kept.isEmpty {
                ContentUnavailableView("Nothing to review", systemImage: "externaldrive",
                                       description: Text("No items over 50 MB left to review."))
            }
        }
        .safeAreaInset(edge: .bottom) {
            NavigationLink(value: Route.large(start: nil)) {
                Text("Start Review").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(items.isEmpty)
            .padding()
            .background(.bar)
        }
        .navigationTitle("Large items")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            CartToolbarItem()
        }
        // largeCount changes whenever an item is kept, deleted or undone, or the library changes.
        .onAppear(perform: reload)
        .onChange(of: model.largeCount, reload)
    }

    private func reload() {
        items = model.largeQueue()
        kept = model.keptLargeItems()
    }

    private func row(_ id: String) -> some View {
        let info = model.info(id)
        var parts: [String] = []
        if let info {
            if info.date != .distantPast {
                parts.append(info.date.formatted(date: .abbreviated, time: .omitted))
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
    }
}

/// A video with a filmstrip timeline under it: drag along the strip to scrub.
/// A video on the device loads straight away; one only in iCloud waits for a tap,
/// so mobile data is never used without asking.
struct VideoPreview: View {
    let asset: PHAsset
    @State private var video = VideoScrubber()

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                if let player = video.player {
                    PlayerLayerView(player: player)
                        .contentShape(Rectangle())
                        .onTapGesture { video.togglePlay() }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityLabel(video.isPlaying ? "Pause video" : "Play video")
                    if !video.isPlaying {
                        playIcon.allowsHitTesting(false)
                    }
                } else {
                    ZoomablePhoto(asset: asset)
                        .allowsHitTesting(false)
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
        }
        .task(id: asset.localIdentifier) {
            await video.load(asset, allowNetwork: false)
        }
        .onDisappear { video.pause() }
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

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        view.playerLayer.player = player
    }
}
