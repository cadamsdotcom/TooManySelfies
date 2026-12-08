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
                            Text("Keep").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        Button {
                            decide(id, delete: true)
                        } label: {
                            Text("Delete").frame(maxWidth: .infinity)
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
                CartButton()
            }
        }
        .onAppear {
            guard !loaded else { return }
            let all = model.largeQueue()
            if let startID, let i = all.firstIndex(of: startID) {
                queue = Array(all[i...] + all[..<i])
            } else {
                queue = all
            }
            loaded = true
        }
    }

    private func details(id: String, asset: PHAsset) -> some View {
        var parts: [String] = []
        if let date = asset.creationDate {
            parts.append(date.formatted(date: .abbreviated, time: .shortened))
        }
        if asset.mediaType == .video {
            parts.append("Video · \(Format.duration(asset.duration))")
        } else {
            parts.append("\(asset.pixelWidth)×\(asset.pixelHeight)")
        }
        return VStack(spacing: 2) {
            Text(Format.bytes(model.size(id), estimated: model.isSizeEstimated(id)))
                .font(.title2.bold())
                .monospacedDigit()
            if model.info(id)?.isShared == true {
                Label("Shared Library: deleting removes it for everyone", systemImage: "person.2")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Text(parts.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("Item \(position + 1) of \(queue.count)")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .monospacedDigit()
        }
        .padding(.vertical, 8)
    }

    private func decide(_ id: String, delete: Bool) {
        model.markLarge(id, delete: delete)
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

    var body: some View {
        List(items, id: \.self) { id in
            row(id)
        }
        .listStyle(.plain)
        .overlay {
            if items.isEmpty {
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
            ToolbarItem(placement: .topBarTrailing) { CartButton() }
        }
        // largeCount changes whenever an item is kept, deleted or undone, or the library changes.
        .onAppear { items = model.largeQueue() }
        .onChange(of: model.largeCount) { items = model.largeQueue() }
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

struct VideoPreview: View {
    let asset: PHAsset
    @State private var player: AVPlayer?
    @State private var loading = false

    var body: some View {
        ZStack {
            if let player {
                VideoPlayer(player: player)
            } else {
                ZoomablePhoto(asset: asset)
                    .allowsHitTesting(false)
                Button {
                    play()
                } label: {
                    if loading {
                        ProgressView().controlSize(.large).tint(.white)
                    } else {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 64))
                            .foregroundStyle(.white)
                            .shadow(radius: 4)
                    }
                }
                .accessibilityLabel("Play video")
            }
        }
        .onDisappear { player?.pause() }
    }

    private func play() {
        guard !loading else { return }
        loading = true
        Task {
            if let item = await ImageLoader.playerItem(for: asset) {
                let newPlayer = AVPlayer(playerItem: item)
                player = newPlayer
                newPlayer.play()
            }
            loading = false
        }
    }
}
