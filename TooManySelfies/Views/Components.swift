import Photos
import SwiftUI

/// Square-ish thumbnail for an asset.
struct AssetThumbnail: View {
    let asset: PHAsset?
    var size: CGFloat = 60
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    var body: some View {
        Color(uiColor: .secondarySystemFill)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipped()
            .task(id: asset?.localIdentifier) {
                image = nil
                guard let asset else { return }
                let px = size * displayScale
                let loaded = await ImageLoader.image(for: asset, targetSize: CGSize(width: px, height: px))
                if !Task.isCancelled { image = loaded }
            }
    }
}

/// Full-size photo with pinch-to-zoom and pan.
/// Zoom is kept when the asset changes, so you can scrub a burst while zoomed on a face.
struct ZoomablePhoto: View {
    let asset: PHAsset
    /// Taps on the picture itself (not the space around it).
    var onTap: (() -> Void)? = nil
    var onDoubleTap: (() -> Void)? = nil
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?
    @State private var zoom: CGFloat = 1
    @State private var baseZoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .modifier(PhotoTaps(onTap: onTap, onDoubleTap: onDoubleTap))
                        .scaleEffect(zoom)
                        .offset(offset)
                } else {
                    ProgressView()
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .clipped()
            .gesture(
                MagnifyGesture()
                    .onChanged { value in
                        zoom = min(6, max(1, baseZoom * value.magnification))
                    }
                    .onEnded { _ in
                        baseZoom = zoom
                        if zoom <= 1.01 { resetZoom() }
                    }
            )
            .simultaneousGesture(
                DragGesture(minimumDistance: 10)
                    .onChanged { value in
                        guard zoom > 1 else { return }
                        offset = CGSize(
                            width: baseOffset.width + value.translation.width,
                            height: baseOffset.height + value.translation.height
                        )
                    }
                    .onEnded { _ in baseOffset = offset }
            )
            .task(id: asset.localIdentifier) {
                // Fast preview first, then full resolution once the user pauses on it.
                if let quick = await ImageLoader.image(
                    for: asset, targetSize: CGSize(width: 400, height: 400), contentMode: .aspectFit
                ), !Task.isCancelled {
                    image = quick
                }
                try? await Task.sleep(for: .milliseconds(150))
                if Task.isCancelled { return }
                let target = CGSize(
                    width: geo.size.width * displayScale * 2,
                    height: geo.size.height * displayScale * 2
                )
                if let full = await ImageLoader.image(for: asset, targetSize: target, contentMode: .aspectFit),
                   !Task.isCancelled {
                    image = full
                }
            }
        }
    }

    private func resetZoom() {
        withAnimation(.snappy) {
            zoom = 1
            baseZoom = 1
            offset = .zero
            baseOffset = .zero
        }
    }
}

/// Single and double tap without the usual wait: the single tap fires at once
/// (rather than after the double-tap timeout), and the double tap fires as well
/// on the second tap. Callers make the double tap win.
private struct PhotoTaps: ViewModifier {
    let onTap: (() -> Void)?
    let onDoubleTap: (() -> Void)?

    func body(content: Content) -> some View {
        if onTap == nil && onDoubleTap == nil {
            content
        } else {
            content
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { onDoubleTap?() }
                .simultaneousGesture(TapGesture().onEnded { onTap?() })
        }
    }
}

struct Badge: View {
    let text: String
    let systemImage: String
    var color: Color = .white

    var body: some View {
        Label(text, systemImage: systemImage)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.ultraThinMaterial, in: Capsule())
            .environment(\.colorScheme, .dark)
    }
}

/// Small determinate ring shown while the scan runs; tap for details.
struct ScanRing: View {
    @Environment(AppModel.self) private var model
    @State private var showInfo = false

    var body: some View {
        if model.isScanning || model.scanJustCompleted {
            Button {
                showInfo = true
            } label: {
                ZStack {
                    if model.scanJustCompleted && !model.isScanning {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Circle().stroke(Color.secondary.opacity(0.3), lineWidth: 3)
                        Circle()
                            .trim(from: 0, to: model.scan.fraction)
                            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                }
                .frame(width: 20, height: 20)
            }
            .accessibilityLabel("Scan progress")
            .popover(isPresented: $showInfo) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.scanStatusText ?? "Scan complete").font(.subheadline.weight(.semibold))
                    Text("New groups are added to the end as they're found.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding()
                .presentationCompactAdaptation(.popover)
            }
        }
    }
}

/// Toolbar button to the checkout, with a count badge.
struct CartButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationLink(value: Route.checkout) {
            Image(systemName: "trash")
                .overlay(alignment: .topTrailing) {
                    if model.cartCount > 0 {
                        Text("\(model.cartCount)")
                            .font(.caption2.bold())
                            .monospacedDigit()
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(.red, in: Capsule())
                            .foregroundStyle(.white)
                            .offset(x: 12, y: -8)
                    }
                }
        }
        .accessibilityLabel("Review and delete, \(model.cartCount) items")
    }
}
