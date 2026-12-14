import Photos
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var bindable = model
        Group {
            if !model.state.introDone {
                OnboardingIntroView()
            } else if !model.state.badgeAsked && model.authStatus == .notDetermined {
                // Only on the way in: someone already set up finds this in Settings instead.
                BadgeIntroView()
            } else if model.isAuthorized && !model.state.firstReadDone {
                LibraryReadingView()
            } else if model.isAuthorized {
                NavigationStack(path: $bindable.path) {
                    HomeView()
                        .navigationDestination(for: Route.self) { route in
                            switch route {
                            case .similarList: SimilarListView()
                            case .duplicatesList: SimilarListView(kind: .duplicates)
                            case .largeList: LargeItemsListView()
                            case .similar(let start): SimilarReviewView(startID: start)
                            case .duplicates(let start): SimilarReviewView(kind: .duplicates, startID: start)
                            case .large(let start): LargeItemsReviewView(startID: start)
                            case .checkout: CheckoutView()
                            case .done: DoneView()
                            }
                        }
                }
            } else if model.authStatus == .notDetermined {
                WelcomeView()
            } else {
                AccessDeniedView(restricted: model.authStatus == .restricted)
            }
        }
    }
}

struct WelcomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            AppIconImage()
            Text("Allow Photo Access")
                .font(.largeTitle.bold())
            Text("Too many selfies? Keep the best one, clear out the rest, and find your biggest videos.\nPhotos are analyzed on your iPhone and never uploaded.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                Task { await model.requestAccess() }
            } label: {
                Text("Allow Photo Access").frame(maxWidth: .infinity)
            }
            .buttonStyle(.action)
            Text("Choose “Allow Full Access” so the whole library can be scanned.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(24)
    }
}

struct AccessDeniedView: View {
    /// Blocked by Screen Time or a device profile: Settings can't change it, so no button.
    var restricted = false

    var body: some View {
        ContentUnavailableView {
            Label("No Photo Access", systemImage: "photo.badge.exclamationmark")
        } description: {
            Text(restricted
                 ? "Photo access is restricted on this iPhone, for example by Screen Time or a device profile."
                 : "TooManySelfies needs access to your photo library. You can allow it in Settings.")
        } actions: {
            if !restricted {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .buttonStyle(.action)
            }
        }
    }
}
