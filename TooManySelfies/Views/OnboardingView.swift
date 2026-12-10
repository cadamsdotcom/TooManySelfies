import SwiftUI

/// First launch, step 1: what the app is for and what it will offer for review.
/// Proceeding asks for photo access.
struct OnboardingIntroView: View {
    @Environment(AppModel.self) private var model
    @State private var customizing = false

    var body: some View {
        VStack(spacing: 24) {
            Spacer(minLength: 0)
            VStack(spacing: 12) {
                AppIconImage()
                Text("TooManySelfies")
                    .font(.largeTitle.bold())
                    .padding(.top, 8)
                Text("Free up space by reviewing similar photos and large videos for deletion.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 12) {
                Text("You’ll review")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                setting(
                    "square.on.square",
                    "Similar photos since \((model.state.similarCutoff ?? Date()).formatted(date: .abbreviated, time: .omitted))"
                )
                setting("externaldrive", "Items of \(Format.bytes(model.state.largeMinBytes)) or more")
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
            Spacer(minLength: 0)
            VStack(spacing: 12) {
                Button {
                    model.finishIntro()
                    if !model.isAuthorized { Task { await model.requestAccess() } }
                } label: {
                    Text("Proceed").frame(maxWidth: .infinity)
                }
                .buttonStyle(.action)
                Button { customizing = true } label: {
                    Text("Customize").frame(maxWidth: .infinity)
                }
                .buttonStyle(.action(.quiet))
                Text("Deleted items go to Recently Deleted and can be recovered for 30 days. Photos are analyzed on your iPhone and never uploaded.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(24)
        .sheet(isPresented: $customizing) {
            NavigationStack {
                Form { CutoffSettings() }
                    .navigationTitle("Customize")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { customizing = false } }
                    }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func setting(_ systemImage: String, _ text: String) -> some View {
        Label {
            Text(text).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
        } icon: {
            Image(systemName: systemImage).foregroundStyle(.secondary)
        }
    }
}

/// First launch, step 2: the library is read and its file sizes measured before Home
/// appears, so the first thing Home shows is real numbers.
struct LibraryReadingView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            AppIconImage()
            Text("Reading your library")
                .font(.largeTitle.bold())
            Text("Finding every photo and video and measuring how much space each one takes. This only takes this long the first time.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Group {
                if model.scan.phase == .measuring {
                    VStack(spacing: 8) {
                        ProgressView(value: model.scan.fraction).tint(Theme.brand)
                        Text("\(Format.number(model.scan.done)) of \(Format.number(model.scan.total)) items")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                } else {
                    ProgressView().tint(Theme.brand)
                }
            }
            .frame(height: 44)
            Spacer()
            Spacer()
        }
        .padding(24)
        .onAppear(perform: finishIfRead)
        .onChange(of: model.libraryLoaded, finishIfRead)
    }

    private func finishIfRead() {
        if model.libraryLoaded { model.finishFirstRead() }
    }
}

/// The app's icon, shaped the way iOS shows it on the Home Screen.
private struct AppIconImage: View {
    var size: CGFloat = 96

    var body: some View {
        Image("AppIconImage")
            .resizable()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// The two settings that decide what's offered for review. Form sections, shared by
/// the first-launch Customize sheet and Settings.
struct CutoffSettings: View {
    @Environment(AppModel.self) private var model

    static let sizes: [Int64] = [50, 100, 200, 500, 1000, 2000, 5000, 10000].map { $0 * 1_000_000 }

    /// The notch nearest the saved size.
    private var sizeIndex: Int {
        let current = model.state.largeMinBytes
        return Self.sizes.indices.min { abs(Self.sizes[$0] - current) < abs(Self.sizes[$1] - current) } ?? 0
    }

    var body: some View {
        Section {
            HStack(spacing: 12) {
                DatePicker(
                    "Review from",
                    selection: Binding(
                        get: { model.state.similarCutoff ?? Date() },
                        set: { model.setSimilarCutoff($0) }
                    ),
                    in: ...Date(),
                    displayedComponents: .date
                )
                // Borderless, so a tap on it isn't taken as a tap on the whole row.
                Button("Reset to 30 Days Ago", systemImage: "arrow.counterclockwise") {
                    model.setSimilarCutoff(AppModel.defaultSimilarCutoff())
                }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .disabled(model.state.similarCutoff == AppModel.defaultSimilarCutoff())
            }
        } header: {
            Text("Similar photos")
        } footer: {
            Text("Defaults to 30 days ago. Groups of similar photos taken before this date are listed under “Before cutoff” and left out of Start Review.")
        }

        Section {
            HStack {
                Text("Minimum size")
                Spacer()
                Text(Format.bytes(model.state.largeMinBytes))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            // One notch per size. The sizes run 1, 2, 5, 10…, so even steps along the
            // slider are roughly even multiples: 50 MB to 10 GB fits in eight stops.
            Slider(
                value: Binding(
                    get: { Double(sizeIndex) },
                    set: { model.setLargeMinimum(Self.sizes[Int($0.rounded())]) }
                ),
                in: 0...Double(Self.sizes.count - 1),
                step: 1
            )
            .sensoryFeedback(.selection, trigger: model.state.largeMinBytes)
            .accessibilityLabel("Minimum size")
            .accessibilityValue(Format.bytes(model.state.largeMinBytes))
            HStack {
                Text(Format.bytes(Self.sizes[0]))
                Spacer()
                Text(Format.bytes(Self.sizes[Self.sizes.count - 1]))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        } header: {
            Text("Large items")
        } footer: {
            Text("Smaller items are listed under “Below size cutoff” and left out of Start Review.")
        }
    }
}
