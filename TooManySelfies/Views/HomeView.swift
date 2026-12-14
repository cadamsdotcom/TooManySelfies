import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var showSensitivity = false
    @State private var confirmRescan = false
    @State private var confirmClear = false

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                // First: it's what the app is doing right now.
                if showsStatus { statusCard }
                similarCard
                largeCard
                // Only when there are duplicates: to remove, or kept.
                if model.duplicatesToRemove > 0 || model.keptDuplicateSets > 0 { duplicatesCard }
                if model.cartCount > 0 { cartCard }
                if model.everythingDone { allDoneCard }
                // Below all the cards: what deleting means, while there's something to delete.
                if model.cartCount > 0 {
                    // Set like the same line under checkout's Delete button.
                    Text("Items go to Recently Deleted and can be recovered for 30 days.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        // As wide as the cards, no narrower.
                        .frame(maxWidth: .infinity)
                }
                if model.authStatus == .limited {
                    Text("TooManySelfies only has access to some of your photos. Allow full access in Settings › Privacy & Security › Photos to scan everything.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                }
            }
            .padding()
            .animation(.easeInOut(duration: 0.25), value: showsStatus)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("TooManySelfies")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HomeMenu(showSensitivity: $showSensitivity, confirmRescan: $confirmRescan, confirmClear: $confirmClear)
            }
        }
        .sheet(isPresented: $showSensitivity) {
            SensitivitySheet()
                .presentationDetents([.medium, .large])
        }
        .confirmationDialog("Rescan entire library?", isPresented: $confirmRescan, titleVisibility: .visible) {
            Button("Rescan") { model.rescanEverything() }
        } message: {
            Text("Every photo is analyzed again. What you've kept and marked for deletion stays.")
        }
        .confirmationDialog("Clear all app data?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear App Data", role: .destructive) { model.clearAllData() }
        } message: {
            Text("Forgets scan results, what you've kept and what's marked for deletion, then starts a fresh scan. Your photos aren't touched.")
        }
    }

    // MARK: Cards

    private var similarCard: some View {
        Card(
            title: "Similar photos",
            icon: .image("AppIconImage"),
            stat: similarStat,
            subtitle: similarSubtitle,
            hasItems: model.summariesReady && model.reviewGroupCount > 0,
            badge: model.summariesReady ? model.reviewGroupCount : 0,
            destination: .similarList,
            // Open even with nothing in it: the list says so, and fills in as the scan finds groups.
            enabled: model.libraryLoaded
        )
    }

    private var duplicatesCard: some View {
        Card(
            title: "Duplicates",
            icon: .image("DuplicatesIcon"),
            stat: model.duplicatesToRemove > 0 ? .value(Format.bytes(model.duplicatesToRemoveBytes)) : .none,
            subtitle: duplicatesSubtitle,
            hasItems: model.duplicatesToRemove > 0,
            badge: model.duplicatesToRemove,
            destination: .duplicatesList,
            enabled: model.libraryLoaded
        )
    }

    private var duplicatesSubtitle: String {
        if model.duplicatesToRemove == 0 {
            return nothingForReview(kept: model.keptDuplicateSets, other: 0, "")
        }
        return Format.plural(model.duplicatesToRemove, "duplicate item")
    }

    /// There's a scan or download to report on, or photos that are only in iCloud.
    private var showsStatus: Bool {
        model.scanStatusText != nil || model.download != nil || model.copyCheck != nil
            || (waitingOnICloud && !model.isScanning)
    }

    /// What the app is doing with the library. A box of its own: the scan feeds both
    /// review cards, and inside one of them it made that card change height as it ran.
    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let status = model.scanStatusText {
                VStack(alignment: .leading, spacing: 6) {
                    if model.isScanning, model.scan.phase == .analyzing || model.scan.phase == .measuring {
                        ProgressView(value: model.scan.fraction).tint(Theme.brand)
                    }
                    Text(status)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let check = model.copyCheck {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: check.fraction).tint(Theme.brand)
                    Text("Looking for duplicates… \(Format.number(check.done)) of \(Format.number(check.total))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            iCloudRow
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .transition(.opacity)
    }

    /// Photos with no usable copy on the device. Downloading is on demand, so it
    /// never uses mobile data without asking.
    @ViewBuilder
    private var iCloudRow: some View {
        if let download = model.download {
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: download.fraction).tint(Theme.brand)
                HStack {
                    Label(
                        "Downloading from iCloud… \(Format.number(download.done)) of \(Format.number(download.total))",
                        systemImage: "icloud.and.arrow.down"
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    Spacer()
                    // Not "Pause": it can't pick up where it left off, only start over on what's left.
                    Button { model.stopICloudDownload() } label: { Text("Stop").tallerHitArea() }
                        .font(.footnote.weight(.semibold))
                }
                if download.failed > 0 {
                    Text("\(Format.plural(download.failed, "photo")) couldn't be downloaded")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        } else if waitingOnICloud && !model.isScanning {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Label(iCloudText, systemImage: "icloud")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    Spacer()
                    Button { model.startICloudDownload() } label: { Text("Download").tallerHitArea() }
                        .font(.footnote.weight(.semibold))
                }
                if model.downloadFailedCount > 0 {
                    Text("\(Format.plural(model.downloadFailedCount, "photo")) couldn't be downloaded last time")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    /// Photos to analyze, or possible copies to check, that need a download first.
    private var waitingOnICloud: Bool { model.iCloudOnlyCount > 0 || model.copiesInICloud > 0 }

    private var iCloudText: String {
        var parts: [String] = []
        if model.iCloudOnlyCount > 0 {
            parts.append("\(Format.plural(model.iCloudOnlyCount, "photo")) \(model.iCloudOnlyCount == 1 ? "is" : "are") only in iCloud")
        }
        if model.copiesInICloud > 0 {
            parts.append("\(Format.plural(model.copiesInICloud, "possible duplicate")) in iCloud")
        }
        return parts.joined(separator: " · ")
    }

    /// What reviewing would free up: the number that matters, so it gets its own line.
    private var similarStat: CardStat {
        if !model.summariesReady { return .loading }
        if model.reclaimableBytes > 0 { return .value("~\(Format.bytes(model.reclaimableBytes))") }
        return model.isScanning ? .loading : .none
    }

    private var similarSubtitle: String {
        if !model.summariesReady { return "Reading your library…" }
        if model.reviewGroupCount == 0 {
            if model.isScanning { return "Looking for similar photos…" }
            return nothingForReview(
                kept: model.keptGroupCount,
                other: 0, ""
            )
        }
        return Format.plural(model.reviewGroupCount, "group")
    }

    private var largeCard: some View {
        Card(
            title: "Large items",
            icon: .image("LargeItemsIcon"),
            stat: largeStat,
            subtitle: largeSubtitle,
            hasItems: model.summariesReady && model.scan.phase != .measuring && model.largeCount > 0,
            badge: model.summariesReady && model.scan.phase != .measuring ? model.largeCount : 0,
            destination: .largeList,
            enabled: model.libraryLoaded
        )
    }

    private var largeSubtitle: String {
        if !model.summariesReady { return "Reading your library…" }
        if model.scan.phase == .measuring { return "Measuring file sizes…" }
        if model.largeCount == 0 {
            return nothingForReview(
                kept: model.keptLargeCount,
                other: model.smallerItemCount, "smaller than \(Format.bytes(model.state.largeMinBytes))"
            )
        }
        return "\(Format.plural(model.largeCount, "item")) over \(Format.bytes(model.state.largeMinBytes))"
    }

    /// "Nothing for review · 3 kept · 12 smaller than 1 GB": what the list still holds,
    /// which is why the card can still be tapped. The card shows the parts as a list.
    private func nothingForReview(kept: Int, other: Int, _ otherLabel: String) -> String {
        var parts = ["Nothing for review"]
        if kept > 0 { parts.append("\(Format.number(kept)) kept") }
        if other > 0 { parts.append("\(Format.number(other)) \(otherLabel)") }
        return parts.joined(separator: subtitlePartSeparator)
    }

    private var largeStat: CardStat {
        guard model.summariesReady, model.scan.phase != .measuring else { return .loading }
        guard model.largeCount > 0 else { return .none }
        return .value(Format.bytes(model.largeBytes, estimated: model.largeHasEstimates))
    }

    /// Everything reviewed and nothing to delete: say so, and offer to look further back.
    private var allDoneCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "party.popper")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("That’s everything!")
                .font(.title3.weight(.semibold))
            if let cutoff = model.state.reviewCutoff {
                Text("That’s everything since \(cutoff.formatted(date: .abbreviated, time: .omitted)).")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button {
                    model.lookFurtherBack()
                } label: {
                    Text("Look Back \(AppModel.lookBackDays) More Days").frame(maxWidth: .infinity)
                }
                .buttonStyle(.action)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    /// Like the others, a link as a whole. Its "Review & Delete" is drawn as a button so the
    /// way to deleting is plain, but it's part of the card: nothing is deleted from Home.
    private var cartCard: some View {
        Card(
            title: "Ready to delete",
            icon: .symbol("trash.fill"),
            stat: model.cartSizeLoading ? .loading : .value(model.cartSizeText),
            // Not "up to": this is what's on the list, not an estimate of what could be.
            statLabel: "Frees",
            subtitle: "\(Format.plural(model.cartCount, "item")) ready for final review",
            badge: model.cartCount,
            destination: .checkout,
            enabled: model.libraryLoaded,
            action: "Review & Delete",
            // Its red stripe is the colour here.
            twoTone: false
        ) {
            DeleteStripe()
        }
    }
}

/// The ☰ menu. Its own view so it only redraws when something it shows changes: as part
/// of `HomeView` it was rebuilt on every scan progress tick, and a menu rebuilt while it's
/// being opened doesn't open.
private struct HomeMenu: View {
    @Environment(AppModel.self) private var model
    @Binding var showSensitivity: Bool
    @Binding var confirmRescan: Bool
    @Binding var confirmClear: Bool

    var body: some View {
        Menu {
            if let last = model.state.lastFullScan {
                Text("Last scan: \(last.formatted(date: .abbreviated, time: .shortened))")
            }
            // These two wait for the library: it's already being read, and the settings
            // sheet would report "0 groups".
            Button("Rescan Entire Library", systemImage: "arrow.clockwise") { confirmRescan = true }
                .disabled(!model.libraryLoaded)
            Button("Settings…", systemImage: "slider.horizontal.3") { showSensitivity = true }
                .disabled(!model.libraryLoaded)
            Divider()
            Button("Clear App Data", systemImage: "xmark.bin", role: .destructive) { confirmClear = true }
        } label: {
            Image(systemName: "line.3.horizontal")
        }
        .accessibilityLabel("Menu")
    }
}

/// Between the parts of a card's subtitle, which then shows each on a line of its own.
/// (VoiceOver reads the subtitle as it is, parts and all.)
private let subtitlePartSeparator = " · "

/// What sits to the left of a card's name.
private enum CardIcon {
    /// A picture in the app icon's style, from the asset catalog.
    case image(String)
    /// A symbol in white on the app icon's coral, the same size and shape as the pictures.
    case symbol(String)
}

/// A card's headline number (a size).
private enum CardStat {
    /// Nothing to show: there's nothing here to free.
    case none
    /// Still being worked out. The label shows, with a placeholder for the number.
    case loading
    case value(String)
}

/// A Home card: the whole card is a link to its screen. Anything in `content` (the delete
/// list's "Review & Delete") is part of the link, not a control of its own.
private struct Card<Content: View>: View {
    let title: String
    let icon: CardIcon
    var stat: CardStat = .none
    /// What the size means, in small capitals above it.
    var statLabel = "Free up to"
    let subtitle: String
    /// There's something to review: the subtitle stands out, semibold and in the primary
    /// colour. Otherwise ("Nothing for review…") it's regular and grey.
    var hasItems = false
    /// How many there are to review, in a red badge on the icon's corner, like an app's.
    /// None at 0.
    var badge = 0
    /// Where a tap anywhere on the card goes.
    let destination: Route
    /// Off: the card can't be tapped (its chevron goes), but still says what it holds.
    var enabled = true
    /// What the card does, when that isn't just its title: VoiceOver reads it as the
    /// button's name, and Voice Control answers to it as well as to the title.
    var action: String? = nil
    /// The bottom half in the buttons' purple. Off: the whole card on its own colour.
    var twoTone = true
    @ViewBuilder var content: Content

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.displayScale) private var displayScale

    /// 48pt at the default text size, which puts its top level with the top of the size's
    /// label ("FREE UP TO"). The same for every card, so the titles line up down the screen.
    @ScaledMetric(relativeTo: .title3) private var iconWidth: CGFloat = 48

    /// The name and the size are set the same, so they read as one line.
    private static var figureFont: Font { .title3.weight(.semibold) }
    private let iconGap: CGFloat = 12
    /// The card's corners.
    private static var cornerRadius: CGFloat { 16 }

    /// The whole card is one button to assistive tech: a button drawn inside it is part of
    /// it, not a second control, so there's never a question of which one a tap means.
    var body: some View {
        NavigationLink(value: destination) { face }
            .buttonStyle(CardPress())
            .disabled(!enabled)
            .accessibilityLabel(action ?? title)
            .accessibilityValue(spokenValue)
            .accessibilityInputLabels(action.map { [$0, title] } ?? [title])
    }

    /// "1 item ready for final review, frees 2.5 MB".
    private var spokenValue: String {
        switch stat {
        case .none: subtitle
        case .loading: "\(subtitle), \(statLabel.lowercased()) calculating"
        case .value(let value): "\(subtitle), \(statLabel.lowercased()) \(value)"
        }
    }

    private var showsChevron: Bool { enabled }

    /// Matches the arrow on the list rows the card leads to.
    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }

    /// Two-tone: the name and size on the card's own colour, and the bottom (the subtitle,
    /// and anything in `content`) on the buttons' purple, edge to edge.
    private var face: some View {
        VStack(spacing: 0) {
            top
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 16) {
                subtitleText
                content
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            // Full strength when there's something to review.
            .background(Theme.brandVivid.opacity(twoTone ? (hasItems ? 1 : 0.2) : 0))
        }
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius))
        .contentShape(RoundedRectangle(cornerRadius: Self.cornerRadius))
    }

    @ViewBuilder
    private var top: some View {
        if typeSize.isAccessibilitySize {
            // No room for the size across from the name: it goes underneath.
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: iconGap) {
                    iconView
                    titleText
                    if showsChevron {
                        Spacer(minLength: 4)
                        chevron
                    }
                }
                statBlock(alignment: .leading)
                    .padding(.leading, iconWidth + iconGap)
            }
        } else {
            // The name and the size share a baseline; the size's label rides above it.
            HStack(alignment: .lastTextBaseline, spacing: iconGap) {
                iconView
                titleText
                Spacer(minLength: 4)
                statBlock(alignment: .trailing)
                    .fixedSize()
                    .layoutPriority(1)
                if showsChevron { chevron }
            }
        }
    }

    /// Shaped like an app icon. A picture's baseline is its bottom edge, which would sit it on
    /// the name's baseline and stand it up above the name; instead it's centred on the name's
    /// capitals, so the name stays on the same line as the size whatever the icon's height.
    private var iconView: some View {
        tile
            .frame(width: iconWidth, height: iconWidth)
            .clipShape(RoundedRectangle(cornerRadius: iconWidth * 0.225, style: .continuous))
            .overlay(alignment: .topTrailing) { badgeView }
            .alignmentGuide(.lastTextBaseline) { $0[VerticalAlignment.center] + capHeight / 2 + lift }
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + capHeight / 2 + lift }
            .accessibilityHidden(true)
    }

    /// The Home Screen's badge, placed the same: measured on iOS 26, its centre 0.04 of the
    /// icon's width in from the icon's corner, so it overhangs the corner by about a third.
    /// A touch bigger than iOS's (0.42 of the icon across), so it reads at this smaller size. Round up to two digits; from three, a pill that grows
    /// leftwards from the same right end. Already said by the subtitle, so not spoken.
    @ViewBuilder
    private var badgeView: some View {
        if badge > 0 {
            let text = Format.number(badge)
            let diameter = iconWidth * 0.46
            let inset = iconWidth * 0.04
            Text(text)
                .font(.system(size: diameter * 0.62))
                .monospacedDigit()
                .foregroundStyle(.white)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, text.count > 2 ? diameter * 0.3 : 0)
                .frame(minWidth: diameter, minHeight: diameter, maxHeight: diameter)
                .background(Color.red, in: Capsule())
                .offset(x: diameter / 2 - inset, y: inset - diameter / 2)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var tile: some View {
        switch icon {
        case .image(let name):
            Image(name).resizable().interpolation(.high)
        case .symbol(let name):
            Rectangle().fill(Theme.coral).overlay {
                Image(systemName: name)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.white)
                    .frame(width: iconWidth * 28 / 48, height: iconWidth * 28 / 48)
            }
        }
    }

    /// Four pixels up from dead centre on the capitals: centred exactly, the icon reads as
    /// low, since it reaches far below the baseline where the text has nothing.
    private var lift: CGFloat { 4 / displayScale }

    /// The height of the name's capitals, at the current text size.
    private var capHeight: CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        return UIFont.preferredFont(forTextStyle: .title3, compatibleWith: traits).capHeight
    }

    private var titleText: some View {
        Text(title).font(Self.figureFont)
    }

    /// A row of its own under the icon, name and size, centred across the card.
    /// Each part (joined by `subtitlePartSeparator`) centred on a line of its own.
    private var subtitleText: some View {
        VStack(spacing: 2) {
            ForEach(Array(subtitle.components(separatedBy: subtitlePartSeparator).enumerated()), id: \.offset) { _, part in
                Text(part)
            }
        }
        .font(.subheadline.weight(hasItems ? .semibold : .regular))
        // White on the full-strength purple.
        .foregroundStyle(hasItems && twoTone ? AnyShapeStyle(.white) : hasItems ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
        .monospacedDigit()
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    /// The label is set apart by size, case and spacing rather than a colour of its own.
    @ViewBuilder
    private func statBlock(alignment: HorizontalAlignment) -> some View {
        if case .none = stat {
        } else {
            VStack(alignment: alignment, spacing: 1) {
                Text(statLabel)
                    .font(.caption2.weight(.semibold))
                    .textCase(.uppercase)
                    .tracking(0.6)
                    .foregroundStyle(.secondary)
                if case .value(let value) = stat {
                    statNumber(value)
                } else {
                    // Sized by a hidden number, so nothing moves when the real one arrives.
                    statNumber("00.0 GB")
                        .hidden()
                        .overlay { LoadingBar().frame(height: 10) }
                        .accessibilityLabel("Calculating")
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func statNumber(_ text: String) -> some View {
        Text(text)
            .font(Self.figureFont)
            .monospacedDigit()
    }
}

/// Stands in for a number that's still being worked out: a grey bar with a highlight
/// sliding across it.
private struct LoadingBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let period: TimeInterval = 1.2

    var body: some View {
        // Driven by the clock rather than a repeating animation: one started with
        // `withAnimation` also animates, forever, any layout change that lands in the
        // same update, which made the cards flicker as the number arrived.
        TimelineView(.animation(paused: reduceMotion)) { context in
            let phase = context.date.timeIntervalSinceReferenceDate
                .truncatingRemainder(dividingBy: Self.period) / Self.period
            Capsule()
                .fill(Color.primary.opacity(0.1))
                .overlay {
                    if !reduceMotion {
                        GeometryReader { geo in
                            let width = geo.size.width * 0.6
                            Capsule()
                                .fill(LinearGradient(
                                    colors: [.clear, Color.primary.opacity(0.2), .clear],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                ))
                                .frame(width: width)
                                .offset(x: -width + (geo.size.width + width) * phase)
                        }
                    }
                }
                .clipShape(Capsule())
        }
    }
}

struct SensitivitySheet: View {

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var percent: Double = 70
    @State private var window: Double = 10
    /// The count is on: wanted here and allowed by iOS.
    @State private var badgeOn = false
    /// iOS has it switched off, and only iOS Settings can switch it back.
    @State private var badgeBlocked = false

    static let windows: [Double] = [5, 10, 30, 60]

    private func showBadge(_ outcome: BadgeOutcome) {
        badgeOn = outcome == .on
        badgeBlocked = outcome == .blockedInSettings
    }

    var body: some View {
        NavigationStack {
            Form {
                CutoffSettings()

                Section {
                    HStack {
                        Text("Look alike")
                        Spacer()
                        Text("\(Int(percent))%")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $percent, in: 55...95, step: 1) { editing in
                        if !editing { model.setSimilarity(percent: percent) }
                    }
                    HStack {
                        Text("Same moment")
                        Spacer()
                        Text("Nearly identical")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                } header: {
                    Text("Similar Photos")
                } footer: {
                    Text("How alike two photos must look to be grouped.")
                }

                Section {
                    Picker("Time between shots", selection: $window) {
                        ForEach(Self.windows, id: \.self) { seconds in
                            Text("\(Int(seconds)) s").tag(seconds)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: window) { _, value in model.setTimeWindow(value) }
                } header: {
                    Text("Time between shots")
                } footer: {
                    Text("Photos are only grouped if they were taken within this many seconds of each other.")
                }

                Section {
                    Toggle("Show count on app icon", isOn: Binding(
                        get: { badgeOn },
                        set: { on in
                            badgeOn = on
                            Task { showBadge(await model.setBadgeEnabled(on)) }
                        }
                    ))
                    Toggle("Include items ready to delete", isOn: Binding(
                        get: { model.state.badgeIncludesCart },
                        set: { model.setBadgeIncludesCart($0) }
                    ))
                    .disabled(!badgeOn)
                    if badgeBlocked {
                        Button("Allow in iOS Settings") {
                            if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                    }
                } header: {
                    Text("App Icon")
                } footer: {
                    Text(badgeBlocked
                        ? "Badges are turned off for TooManySelfies in iOS Settings."
                        : "How many groups and large items are for review, and duplicates to remove. TooManySelfies never sends alerts.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onAppear {
                percent = model.state.similarityPercent
                window = model.state.timeWindow
            }
            // On appearing, and on coming back from iOS Settings, where it may have changed.
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                if badgeBlocked {
                    showBadge(await model.setBadgeEnabled(true))
                } else {
                    badgeOn = await model.badgeAllowed()
                }
            }
        }
    }
}

extension Card where Content == EmptyView {
    /// A card that is a link as a whole, with nothing below its subtitle.
    init(
        title: String, icon: CardIcon, stat: CardStat = .none, statLabel: String = "Free up to",
        subtitle: String, hasItems: Bool = false, badge: Int = 0, destination: Route, enabled: Bool
    ) {
        self.init(
            title: title, icon: icon, stat: stat, statLabel: statLabel, subtitle: subtitle, hasItems: hasItems,
            badge: badge, destination: destination, enabled: enabled
        ) { EmptyView() }
    }
}

/// "Review & Delete" in a red stripe across the bottom of the card:
/// full width, out to the card's edges, so the card's own corners round its bottom ones.
/// Part of the card's link, not a button of its own. Dimmed like a button when disabled.
private struct DeleteStripe: View {
    @Environment(\.isEnabled) private var isEnabled
    /// The padding around the card's bottom half, which the stripe reaches past.
    private let sidePadding: CGFloat = 18
    private let bottomPadding: CGFloat = 14

    var body: some View {
        Text("Review & Delete")
            .font(.body.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.vertical, 14)
        .padding(.horizontal, sidePadding)
        .frame(maxWidth: .infinity)
        .background(Color.red)
        .opacity(isEnabled ? 1 : 0.4)
        .padding(.horizontal, -sidePadding)
        .padding(.bottom, -bottomPadding)
    }
}

/// A whole card as a button: it dims a little while pressed, like the action buttons.
private struct CardPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
