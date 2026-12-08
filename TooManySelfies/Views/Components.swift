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
    var onLongPress: (() -> Void)? = nil
    /// Horizontal swipe when not zoomed in: +1 for next (swipe left), -1 for previous.
    var onSwipe: ((Int) -> Void)? = nil
    /// Whether there's a photo in that direction; if not, the swipe rubber-bands and bounces back.
    var canSwipe: ((Int) -> Bool)? = nil
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: UIImage?
    @State private var zoom: CGFloat = 1
    @State private var baseZoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero
    /// How far the photo follows the finger during a swipe.
    @State private var swipeOffset: CGFloat = 0
    /// Where the next photo slides in from, once its preview has loaded.
    @State private var entryOffset: CGFloat?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .modifier(PhotoTaps(onTap: onTap, onLongPress: onLongPress))
                        .scaleEffect(zoom)
                        .offset(offset)
                        .offset(x: swipeOffset)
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
                        if zoom > 1 {
                            offset = CGSize(
                                width: baseOffset.width + value.translation.width,
                                height: baseOffset.height + value.translation.height
                            )
                        } else if onSwipe != nil, abs(value.translation.width) > abs(value.translation.height) {
                            let dx = value.translation.width
                            let blocked = canSwipe?(dx < 0 ? 1 : -1) == false
                            swipeOffset = blocked ? rubberBand(dx, limit: geo.size.width / 2) : dx
                        }
                    }
                    .onEnded { value in
                        if zoom > 1 {
                            baseOffset = offset
                            return
                        }
                        guard let onSwipe else { return }
                        let dx = value.predictedEndTranslation.width
                        let step = dx < 0 ? 1 : -1
                        guard abs(dx) > 80, abs(value.translation.width) > abs(value.translation.height),
                              canSwipe?(step) != false else {
                            withAnimation(.spring(duration: 0.35, bounce: 0.3)) { swipeOffset = 0 }
                            return
                        }
                        if reduceMotion {
                            swipeOffset = 0
                            onSwipe(step)
                            return
                        }
                        // Slide out; the next photo slides in from the other side once loaded.
                        let width = geo.size.width
                        withAnimation(.easeIn(duration: 0.12)) {
                            swipeOffset = -CGFloat(step) * width
                        } completion: {
                            entryOffset = CGFloat(step) * width
                            onSwipe(step)
                        }
                    }
            )
            .task(id: asset.localIdentifier) {
                // Fast preview first, then full resolution once the user pauses on it.
                if let quick = await ImageLoader.image(
                    for: asset, targetSize: CGSize(width: 400, height: 400), contentMode: .aspectFit
                ), !Task.isCancelled {
                    image = quick
                }
                if let entry = entryOffset {
                    entryOffset = nil
                    swipeOffset = entry
                    withAnimation(.snappy(duration: 0.25)) { swipeOffset = 0 }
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

    /// Drag distance with increasing resistance, approaching `limit`.
    private func rubberBand(_ x: CGFloat, limit: CGFloat) -> CGFloat {
        let d = max(limit, 1)
        let stretched = (1 - 1 / (abs(x) * 0.55 / d + 1)) * d
        return x < 0 ? -stretched : stretched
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

/// Tap and long-press on the picture. A quick tap fires as soon as the finger lifts.
private struct PhotoTaps: ViewModifier {
    let onTap: (() -> Void)?
    let onLongPress: (() -> Void)?

    func body(content: Content) -> some View {
        if onTap == nil && onLongPress == nil {
            content
        } else {
            content
                .contentShape(Rectangle())
                .onTapGesture { onTap?() }
                .onLongPressGesture(minimumDuration: 0.4) { onLongPress?() }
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

/// Toolbar item for the checkout, with a count badge. Its own item (not in a group)
/// so iOS 26 can draw the system badge on top of the glass button instead of clipping it.
struct CartToolbarItem: ToolbarContent {
    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) { CartButton() }
    }
}

private struct CartButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if #available(iOS 26, *) {
            link.badge(model.cartCount)
        } else {
            link
        }
    }

    private var link: some View {
        NavigationLink(value: Route.checkout) {
            Image(systemName: "trash")
                .overlay(alignment: .topTrailing) {
                    if #unavailable(iOS 26), model.cartCount > 0 {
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

/// A list section whose header toggles its rows. Starts collapsed.
struct CollapsibleSection<Content: View>: View {
    let title: String
    let count: Int
    @ViewBuilder var content: Content
    @State private var expanded = false

    var body: some View {
        Section {
            if expanded { content }
        } header: {
            Button {
                withAnimation { expanded.toggle() }
            } label: {
                HStack {
                    Text("\(title) (\(count))")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(expanded ? "Collapses the section" : "Expands the section")
        }
    }
}
