import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var showSensitivity = false
    @State private var confirmRescan = false
    @State private var confirmClear = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                similarCard
                largeCard
                if model.cartCount > 0 { cartCard }
                if model.authStatus == .limited {
                    Text("TooManySelfies only has access to some of your photos. Allow full access in Settings › Privacy & Security › Photos to scan everything.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                }
            }
            .padding()
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("TooManySelfies")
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
            Text("Every photo is analyzed again. Your decisions and cart are kept.")
        }
        .confirmationDialog("Clear all app data?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear App Data", role: .destructive) { model.clearAllData() }
        } message: {
            Text("Forgets scan results, decisions and the cart, then starts a fresh scan. Your photos aren't touched.")
        }
    }

    // MARK: Cards

    private var similarCard: some View {
        Card(
            title: "Similar photos",
            systemImage: "square.on.square",
            stat: similarStat,
            subtitle: similarSubtitle
        ) {
            // Skipped when it would repeat the subtitle (e.g. "Reading your library…").
            if let status = model.scanStatusText, status != similarSubtitle {
                VStack(alignment: .leading, spacing: 6) {
                    if model.isScanning, model.scan.phase == .analyzing || model.scan.phase == .measuring {
                        ProgressView(value: model.scan.fraction)
                    }
                    HStack {
                        Text(status)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        Spacer()
                        if model.state.scanPaused {
                            Button { model.togglePause() } label: { Text("Resume").tallerHitArea() }
                                .font(.footnote.weight(.semibold))
                        }
                    }
                }
            }
            iCloudRow
            NavigationLink(value: Route.similarList) {
                Text("Review").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!model.libraryLoaded || model.reviewGroupCount + model.keptGroupCount == 0)
        }
    }

    /// Photos with no usable copy on the device. Downloading is on demand, so it
    /// never uses mobile data without asking.
    @ViewBuilder
    private var iCloudRow: some View {
        if let download = model.download {
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: download.fraction)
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
        } else if model.iCloudOnlyCount > 0 && !model.isScanning {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Label(
                        "\(Format.plural(model.iCloudOnlyCount, "photo")) \(model.iCloudOnlyCount == 1 ? "is" : "are") only in iCloud",
                        systemImage: "icloud"
                    )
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

    /// What reviewing would free up: the number that matters, so it gets its own line.
    private var similarStat: String? {
        model.indexReady && model.reclaimableBytes > 0 ? "~\(Format.bytes(model.reclaimableBytes))" : nil
    }

    private var similarSubtitle: String {
        if !model.indexReady { return "Reading your library…" }
        if model.reviewGroupCount == 0 && model.keptGroupCount == 0 {
            if model.isScanning && !model.state.scanPaused { return "Looking for similar photos…" }
            // Paused part-way: "nothing to review" would be a guess.
            if model.state.scanPaused && model.scan.phase != .complete { return "No groups found yet" }
            return "Nothing to review"
        }
        var text = "\(Format.plural(model.reviewGroupCount, "group")) to review"
        if model.keptGroupCount > 0 { text += " · \(model.keptGroupCount) kept" }
        return text
    }

    private var largeCard: some View {
        Card(
            title: "Large items",
            systemImage: "externaldrive",
            stat: largeStat,
            subtitle: largeSubtitle
        ) {
            NavigationLink(value: Route.largeList) {
                Text("Review").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!model.libraryLoaded || model.largeCount + model.keptLargeCount == 0)
        }
    }

    private var largeSubtitle: String {
        if !model.indexReady { return "Reading your library…" }
        if model.scan.phase == .measuring { return "Measuring file sizes…" }
        var text = "\(Format.plural(model.largeCount, "item")) over 50 MB"
        if model.keptLargeCount > 0 { text += " · \(model.keptLargeCount) kept" }
        return text
    }

    private var largeStat: String? {
        guard model.indexReady, model.scan.phase != .measuring, model.largeCount > 0 else { return nil }
        return Format.bytes(model.largeBytes, estimated: model.largeHasEstimates)
    }

    private var cartCard: some View {
        Card(
            title: "Ready to delete",
            systemImage: "trash",
            stat: model.cartSizeLoading ? nil : model.cartSizeText,
            subtitle: model.cartSizeLoading
                ? "\(Format.plural(model.cartCount, "item")) · \(model.cartSizeText)"
                : Format.plural(model.cartCount, "item")
        ) {
            NavigationLink(value: Route.checkout) {
                Text("Review & Delete").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(!model.libraryLoaded)
            Text("Items go to Recently Deleted and can be recovered for 30 days.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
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
            Button(
                model.state.scanPaused ? "Resume Scanning" : "Pause Scanning",
                systemImage: model.state.scanPaused ? "play" : "pause"
            ) {
                model.togglePause()
            }
            // These two wait for the library: it's already being read, and the settings
            // sheet would report "0 groups".
            Button("Rescan Entire Library", systemImage: "arrow.clockwise") { confirmRescan = true }
                .disabled(!model.libraryLoaded)
            Toggle(
                "Keep Screen Awake While Scanning",
                isOn: Binding(get: { model.state.keepAwake }, set: { model.setKeepAwake($0) })
            )
            Button("Similarity Settings…", systemImage: "slider.horizontal.3") { showSensitivity = true }
                .disabled(!model.libraryLoaded)
            Divider()
            Button("Clear App Data", systemImage: "xmark.bin", role: .destructive) { confirmClear = true }
        } label: {
            Image(systemName: "line.3.horizontal")
        }
        .accessibilityLabel("Menu")
    }
}

private struct Card<Content: View>: View {
    let title: String
    let systemImage: String
    /// The card's headline number (a size), when there is one.
    var stat: String? = nil
    let subtitle: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: systemImage).foregroundStyle(.tint)
                Text(title).font(.headline)
            }
            VStack(alignment: .leading, spacing: 2) {
                if let stat {
                    Text(stat)
                        .font(.title2.bold())
                        .monospacedDigit()
                }
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            content
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

struct SensitivitySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var percent: Double = 70
    @State private var window: Double = 10

    static let windows: [Double] = [5, 10, 30, 60]

    var body: some View {
        NavigationStack {
            Form {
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
                    Text("\(Format.plural(model.groups.count, "group")) with these settings")
                        .monospacedDigit()
                }
            }
            .navigationTitle("Similarity Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onAppear {
                percent = model.state.similarityPercent
                window = model.state.timeWindow
            }
        }
    }
}
