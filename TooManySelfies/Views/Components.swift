import Photos
import SwiftUI

/// The app's look, in one place.
enum Theme {
    /// The blue of the shirt in the icon (#7684FF to #4450D6), with a gentler shift across
    /// a button. It's the icon's own contrast to its coral background, and it can't be
    /// mistaken for delete red, keep green, warning orange, Best yellow or favorite pink.
    /// Used as a filled surface: the main button on a screen, and scan progress.
    static let brand = LinearGradient(
        colors: [Color(red: 0.431, green: 0.486, blue: 0.973), Color(red: 0.333, green: 0.376, blue: 0.890)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
    /// `brand`, more vivid: saturated, and sweeping from blue to violet across the bottom
    /// of a Home card. Dimmed by opacity when the card has nothing to review.
    static let brandVivid = LinearGradient(
        colors: [Color(red: 0.459, green: 0.553, blue: 1.0), Color(red: 0.443, green: 0.302, blue: 0.976)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
    /// The app icon's background (#FF9A5A to #FF3D7F), for tiles drawn to sit beside it.
    static let coral = LinearGradient(
        colors: [Color(red: 1, green: 0.604, blue: 0.353), Color(red: 1, green: 0.239, blue: 0.498)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
    /// The gradient's midpoint, for surfaces that only take one colour, like tinted glass.
    static let brandTint = Color(red: 0.382, green: 0.431, blue: 0.932)
    static let buttonRadius: CGFloat = 14
}

/// The app's action buttons: one shape, three meanings.
struct ActionButtonStyle: ButtonStyle {
    enum Kind {
        /// The way forward on this screen. Goes somewhere or starts something.
        case primary
        /// Marks photos for deletion, deletes them, or opens the delete list.
        case destructive
        /// Keeps things as they are.
        case quiet
    }

    var kind: Kind = .primary

    func makeBody(configuration: Configuration) -> some View {
        ActionFace(kind: kind, pressed: configuration.isPressed) { configuration.label }
    }
}

/// How an action button looks, for a label that is part of something bigger that's tapped
/// (a Home card) rather than a button of its own. A view of its own so it can read whether
/// it's enabled.
struct ActionFace<Label: View>: View {
    var kind: ActionButtonStyle.Kind = .primary
    var pressed = false
    @ViewBuilder let label: Label
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous)
        label
            .font(.body.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 18)
            .frame(minHeight: 50)
            .foregroundStyle(.white)
            .background(fill, in: shape)
            .contentShape(shape)
            .opacity(isEnabled ? (pressed ? 0.7 : 1) : 0.4)
    }

    private var fill: AnyShapeStyle {
        switch kind {
        case .primary: AnyShapeStyle(Theme.brand)
        case .destructive: AnyShapeStyle(Color.red)
        case .quiet: AnyShapeStyle(Color(uiColor: .tertiarySystemFill))
        }
    }
}

extension ButtonStyle where Self == ActionButtonStyle {
    static var action: ActionButtonStyle { ActionButtonStyle() }
    static func action(_ kind: ActionButtonStyle.Kind) -> ActionButtonStyle { ActionButtonStyle(kind: kind) }
}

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
struct ZoomablePhoto: View {
    let asset: PHAsset
    /// Taps on the picture itself (not the space around it).
    var onTap: (() -> Void)? = nil
    var onLongPress: (() -> Void)? = nil
    /// In a pager: whether this is the page on screen. Zoom resets when it stops being current.
    var isCurrent = true
    /// Called when the photo zooms in (true) or back out (false), so a pager can stop paging.
    var onZoomChange: ((Bool) -> Void)? = nil
    /// What VoiceOver reads for the photo. With it, a double-tap does `onTap` and
    /// `longPressActionName` appears as an action for `onLongPress`.
    var accessibilityText: String? = nil
    var longPressActionName: String? = nil
    /// In a pager: the photos either side, loaded at full resolution while this one is
    /// on screen, so a swipe lands on a sharp photo.
    var neighbors: [PHAsset] = []
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?
    /// Loading finished with nothing to show (deleted, or iCloud unreachable).
    @State private var failed = false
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
                        .modifier(PhotoTaps(onTap: onTap, onLongPress: onLongPress))
                        .scaleEffect(zoom)
                        .offset(offset)
                } else if failed {
                    Label("Couldn’t load photo", systemImage: "photo.badge.exclamationmark")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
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
                        offset = clamped(offset, in: geo.size)
                    }
                    .onEnded { _ in
                        baseZoom = zoom
                        if zoom <= 1.01 { resetZoom() }
                    }
            )
            // Panning only while zoomed in; otherwise drags go to the enclosing pager.
            .simultaneousGesture(
                DragGesture(minimumDistance: 10)
                    .onChanged { value in
                        offset = clamped(CGSize(
                            width: baseOffset.width + value.translation.width,
                            height: baseOffset.height + value.translation.height
                        ), in: geo.size)
                    }
                    .onEnded { _ in baseOffset = offset },
                including: zoom > 1 ? .all : .subviews
            )
            .modifier(PhotoAccessibility(
                text: accessibilityText, onTap: onTap,
                longPressName: longPressActionName, onLongPress: onLongPress
            ))
            .onChange(of: zoom > 1) { _, zoomedIn in onZoomChange?(zoomedIn) }
            .onChange(of: isCurrent) { _, current in
                if !current { resetZoom(animated: false) }
            }
            .task(id: asset.localIdentifier) {
                failed = false
                let target = fullTarget(geo.size)
                // Seen already, or loaded ahead: sharp straight away.
                if let ready = DisplayImages.shared.cached(asset, targetSize: target) {
                    image = ready
                    return
                }
                // Otherwise a fast preview first, then full resolution once the user pauses on it.
                let quick = await ImageLoader.image(
                    for: asset, targetSize: CGSize(width: 400, height: 400), contentMode: .aspectFit
                )
                if Task.isCancelled { return }
                // The sharp one may have arrived meanwhile (loaded ahead): never go back to the preview.
                if let ready = DisplayImages.shared.cached(asset, targetSize: target) {
                    image = ready
                    return
                }
                if let quick { image = quick }
                try? await Task.sleep(for: .milliseconds(150))
                if Task.isCancelled { return }
                let full = await DisplayImages.shared.image(for: asset, targetSize: target)
                if Task.isCancelled { return }
                if let full {
                    image = full
                } else if image == nil {
                    failed = true
                }
            }
            // Load the photos either side while this one is on screen.
            .task(id: isCurrent) {
                guard isCurrent, !neighbors.isEmpty else { return }
                DisplayImages.shared.prefetch(neighbors, targetSize: fullTarget(geo.size))
            }
        }
    }

    /// Full resolution for this view: twice the screen's pixels, for zooming in.
    private func fullTarget(_ size: CGSize) -> CGSize {
        CGSize(width: size.width * displayScale * 2, height: size.height * displayScale * 2)
    }

    /// Keeps the zoomed photo's edges from being dragged inside the view.
    private func clamped(_ proposed: CGSize, in container: CGSize) -> CGSize {
        guard let size = image?.size, size.width > 0, size.height > 0 else { return .zero }
        let fit = min(container.width / size.width, container.height / size.height)
        let maxX = max(0, (size.width * fit * zoom - container.width) / 2)
        let maxY = max(0, (size.height * fit * zoom - container.height) / 2)
        return CGSize(
            width: min(maxX, max(-maxX, proposed.width)),
            height: min(maxY, max(-maxY, proposed.height))
        )
    }

    private func resetZoom(animated: Bool = true) {
        withAnimation(animated ? .snappy : nil) {
            zoom = 1
            baseZoom = 1
            offset = .zero
            baseOffset = .zero
        }
    }
}

/// Tap and long-press on the picture. A quick tap fires as soon as the finger lifts.
/// Also used by controls over the photo that take the same touches as it does.
struct PhotoTaps: ViewModifier {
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

/// Makes a photo one VoiceOver element whose actions match its tap and long-press.
private struct PhotoAccessibility: ViewModifier {
    let text: String?
    let onTap: (() -> Void)?
    let longPressName: String?
    let onLongPress: (() -> Void)?

    func body(content: Content) -> some View {
        if let text {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(text)
                .accessibilityAddTraits(onTap == nil ? .isImage : [.isImage, .isButton])
                .accessibilityAction { onTap?() }
                .accessibilityActions {
                    if let longPressName, let onLongPress {
                        Button(longPressName, action: onLongPress)
                    }
                }
        } else {
            content
        }
    }
}

extension View {
    /// A taller touch target for small text buttons and badges, without moving anything.
    func tallerHitArea(_ extra: CGFloat = 12) -> some View {
        padding(.vertical, extra).contentShape(Rectangle()).padding(.vertical, -extra)
    }
}

/// "That's everything!": the end of a review, and a list with nothing left in it. When
/// something is on the delete list, it offers the way there.
struct AllDone: View {
    @Environment(AppModel.self) private var model
    /// A line under the title, when there's something to add.
    var detail: String? = nil

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "party.popper")
                .font(.system(size: 64))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("That’s everything!").font(.title2.bold())
            if let detail {
                Text(detail).foregroundStyle(.secondary)
            }
            if model.cartCount > 0 {
                NavigationLink(value: Route.checkout) {
                    Text("Review & Delete \(Format.plural(model.cartCount, "item"))")
                }
                .buttonStyle(.action(.destructive))
            }
        }
        .multilineTextAlignment(.center)
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                            .stroke(Theme.brand, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                }
                .frame(width: 20, height: 20)
            }
            .accessibilityLabel("Scan progress")
            .accessibilityValue(model.isScanning ? "\(Int(model.scan.fraction * 100)) percent" : "Complete")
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
/// It's the way onward, not one more tool: the spacer sets it apart from the buttons
/// beside it, and its glass is tinted the brand blue (glass takes a flat tint, not a gradient).
struct CartToolbarItem: ToolbarContent {
    var body: some ToolbarContent {
        if #available(iOS 26, *) {
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
        }
        ToolbarItem(placement: .topBarTrailing) { CartButton() }
    }
}

private struct CartButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if #available(iOS 26, *) {
            // The toolbar badge is only read when the item is created, so recreate it
            // when the count changes or it shows a stale number.
            link
                .buttonStyle(.glassProminent)
                .tint(Theme.brandTint)
                .badge(model.cartCount)
                .id(model.cartCount)
        } else {
            link
        }
    }

    private var onGlass: Bool {
        if #available(iOS 26, *) { true } else { false }
    }

    private var link: some View {
        NavigationLink(value: Route.checkout) {
            Image(systemName: "arrow.right")
                // White on the tinted glass in both appearances: left to the button style,
                // it's dark in Dark Mode. Before iOS 26 there's no glass, so the usual tint.
                .foregroundStyle(onGlass ? AnyShapeStyle(.white) : AnyShapeStyle(.tint))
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
        // Nothing marked for deletion: Review & Delete would open on an empty list.
        .disabled(model.cartCount == 0)
    }
}

/// A heading inside a list that runs on past it: "For Review (321)" above what's
/// offered for review, "Below size cutoff (5,678)" where that stops.
struct ListMarker: View {
    let title: String
    let count: Int
    var detail: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(title) (\(Format.number(count)))")
                .font(.headline)
                .monospacedDigit()
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)
        .listRowSeparator(.hidden, edges: .top)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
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
                    Text("\(title) (\(Format.number(count)))")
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
