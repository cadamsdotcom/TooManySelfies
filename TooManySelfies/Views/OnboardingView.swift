import SwiftUI

/// First launch, step 1: what the app is for and what it will offer for review.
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
                OnboardingPoint(
                    "square.on.square",
                    "Similar photos since \((model.state.reviewCutoff ?? Date()).formatted(date: .abbreviated, time: .omitted))"
                )
                OnboardingPoint("externaldrive", "Items of \(Format.bytes(model.state.largeMinBytes)) or more")
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
            Spacer(minLength: 0)
            VStack(spacing: 12) {
                Button {
                    model.finishIntro()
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

}

/// A line in an onboarding screen's box: the same on every screen.
private struct OnboardingPoint: View {
    let systemImage: String
    let text: String

    init(_ systemImage: String, _ text: String) {
        self.systemImage = systemImage
        self.text = text
    }

    var body: some View {
        Label {
            // Wraps rather than shrinking, so every line is the same size.
            Text(text).font(.headline).fixedSize(horizontal: false, vertical: true)
        } icon: {
            // One width for every symbol, so the lines of text start level.
            Image(systemName: systemImage).foregroundStyle(.secondary).frame(width: 28)
        }
    }
}

/// First launch, step 2: the offer of a count on the app icon, which can be skipped.
/// Either way the next screen is the one that asks for photo access, at a tap.
struct BadgeIntroView: View {
    @Environment(AppModel.self) private var model
    @State private var busy = false

    var body: some View {
        VStack(spacing: 24) {
            Spacer(minLength: 0)
            VStack(spacing: 12) {
                AppIconImage()
                    .overlay(alignment: .topTrailing) {
                        Text("12")
                            .font(.headline)
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(.red, in: Circle())
                            .offset(x: 12, y: -12)
                            .accessibilityHidden(true)
                    }
                Text("See review count?")
                    .font(.largeTitle.bold())
                    .padding(.top, 8)
                Text("TooManySelfies helps you remove similar, duplicate and large photos and videos. The number on the app icon tells you how much needs review.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 12) {
                Text("The count includes")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                OnboardingPoint("square.on.square", "Similar photos for review")
                OnboardingPoint("plus.square.on.square", "Duplicates to remove")
                OnboardingPoint("externaldrive", "Large items for review")
                OnboardingPoint("trash", "Items ready to delete")
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
            Spacer(minLength: 0)
            VStack(spacing: 12) {
                Button { proceed(showCount: true) } label: {
                    Text("Show Count on App Icon").frame(maxWidth: .infinity)
                }
                .buttonStyle(.action)
                Button { proceed(showCount: false) } label: {
                    Text("Not Now").frame(maxWidth: .infinity)
                }
                .buttonStyle(.action(.quiet))
                Text("iOS will ask to allow notifications: that’s how an app shows a count. TooManySelfies never sends alerts or sounds. You can change this later in Settings.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .disabled(busy)
        }
        .padding(24)
    }

    private func proceed(showCount: Bool) {
        busy = true
        Task {
            if showCount { _ = await model.setBadgeEnabled(true) }
            model.finishBadgeIntro()
        }
    }
}

/// First launch, step 3: the library is read and its file sizes measured before Home
/// appears, so the first thing Home shows is real numbers.
struct LibraryReadingView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            AppIconImage()
            Text("Reading your library")
                .font(.largeTitle.bold())
            Text("Reading your photos and videos. You can start reviewing on the next screen.")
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
struct AppIconImage: View {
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
                        get: { model.state.reviewCutoff ?? Date() },
                        set: { model.setReviewCutoff($0) }
                    ),
                    in: ...Date(),
                    displayedComponents: .date
                )
                // Borderless, so a tap on it isn't taken as a tap on the whole row.
                Button("Reset to Today", systemImage: "arrow.counterclockwise") {
                    model.setReviewCutoff(Date())
                }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .disabled(model.state.reviewCutoff == Calendar.current.startOfDay(for: Date()))
            }
        } header: {
            Text("Similar Photos & Duplicates")
        } footer: {
            Text("Defaults to 7 days ago. Similar photos and duplicates taken before this date are listed under “Before cutoff”.")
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
            Text("Large Items")
        } footer: {
            Text("Smaller items are listed under “Below size cutoff”.")
        }
    }
}
