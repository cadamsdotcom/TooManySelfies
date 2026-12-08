import SwiftUI

/// The "checkout": every pending deletion, reviewable and editable, applied as one batch.
struct CheckoutView: View {
    @Environment(AppModel.self) private var model
    @State private var working = false
    @State private var confirmClear = false
    @State private var showError = false

    var body: some View {
        let cart = model.state.cart
        let decisionIDs = orderedUnique(cart.compactMap(\.decisionID))
        let large = cart.filter { $0.source == .large }

        Group {
            if cart.isEmpty {
                ContentUnavailableView(
                    "Nothing to delete yet",
                    systemImage: "trash",
                    description: Text("Photos you choose to delete while reviewing will appear here.")
                )
            } else {
                List {
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(Format.plural(cart.count, "item")) · \(model.cartSizeText)")
                                .font(.title3.bold())
                                .monospacedDigit()
                            Text(summaryLine(groups: decisionIDs.count, large: large.count))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            if model.cartEstimatedCount > 0 && !model.cartSizeLoading {
                                Text("\(Format.plural(model.cartEstimatedCount, "size")) estimated (originals in iCloud).")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if model.cartSharedCount > 0 {
                                Label(
                                    "\(Format.plural(model.cartSharedCount, "item")) from a Shared Library: deleting removes \(model.cartSharedCount == 1 ? "it" : "them") for everyone.",
                                    systemImage: "person.2"
                                )
                                .font(.caption)
                                .foregroundStyle(.orange)
                            }
                            if model.cartFavoriteCount > 0 {
                                HStack(alignment: .firstTextBaseline) {
                                    Label(
                                        "\(Format.plural(model.cartFavoriteCount, "favorite")) will be deleted.",
                                        systemImage: "heart.fill"
                                    )
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.pink)
                                    Spacer()
                                    Button("Keep \(model.cartFavoriteCount == 1 ? "It" : "Them")") {
                                        model.keepFavoritesInCart()
                                    }
                                    .font(.caption.weight(.semibold))
                                    .buttonStyle(.borderless)
                                }
                                .padding(.top, 2)
                            }
                            Text("Long-press a photo to preview it or keep it instead. Swipe a row to undo it.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.top, 4)
                        }
                    }

                    if !decisionIDs.isEmpty {
                        Section("Similar groups") {
                            ForEach(decisionIDs, id: \.self) { decisionID in
                                CheckoutGroupRow(decisionID: decisionID)
                                    .swipeActions {
                                        Button("Undo Group") { model.undoDecision(decisionID) }
                                            .tint(.orange)
                                    }
                            }
                        }
                    }

                    if !large.isEmpty {
                        Section("Large items") {
                            ForEach(large) { item in
                                LargeItemRow(assetID: item.assetID)
                                    .swipeActions {
                                        Button("Keep") { model.undoLarge(item.assetID) }
                                            .tint(.green)
                                    }
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .safeAreaInset(edge: .bottom) { proceedBar(count: cart.count) }
            }
        }
        .navigationTitle("Review & Delete")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !cart.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Clear") { confirmClear = true }
                }
            }
        }
        .confirmationDialog("Clear everything from the cart?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear Cart", role: .destructive) { model.clearCart() }
        } message: {
            Text("Groups go back to “to review”. Nothing is deleted.")
        }
        .alert("Nothing was deleted", isPresented: $showError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The deletion was cancelled. Your cart is unchanged.")
        }
    }

    private func proceedBar(count: Int) -> some View {
        VStack(spacing: 6) {
            Button {
                proceed()
            } label: {
                Group {
                    if working {
                        ProgressView().tint(.white)
                    } else {
                        Text(model.cartSizeLoading
                            ? "Delete \(Format.plural(count, "item"))"
                            : "Delete \(Format.plural(count, "item")) (\(model.cartSizeText))")
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.large)
            .disabled(working)
            Text("Items go to Recently Deleted and can be recovered for 30 days.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding()
        .background(.bar)
    }

    private func proceed() {
        working = true
        Task {
            let ok = await model.checkout()
            working = false
            if ok {
                model.path = [.done]
            } else {
                showError = true
            }
        }
    }

    private func summaryLine(groups: Int, large: Int) -> String {
        var parts: [String] = []
        if groups > 0 { parts.append("From \(Format.plural(groups, "similar group"))") }
        if large > 0 { parts.append("\(Format.plural(large, "large item"))") }
        return parts.joined(separator: " · ")
    }

    private func orderedUnique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }
}

private struct CheckoutGroupRow: View {
    @Environment(AppModel.self) private var model
    let decisionID: String

    var body: some View {
        let members = model.members(ofDecision: decisionID)
        let deleting = members.filter { model.isInCart($0) }
        let firstDate = members.first.flatMap { model.info($0)?.date }

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(firstDate?.formatted(date: .abbreviated, time: .shortened) ?? "")
                Spacer()
                Text("Keeping \(members.count - deleting.count) of \(members.count)")
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline)
            .monospacedDigit()

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(members, id: \.self) { id in
                        let inCart = deleting.contains(id)
                        let favorite = model.isFavorite(id)
                        AssetThumbnail(asset: model.asset(id), size: 64)
                            .frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .opacity(inCart ? 1 : 0.4)
                            .favoriteMarker(favorite, deleting: inCart)
                            .overlay(alignment: .topTrailing) {
                                if inCart {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.white, .red)
                                        .padding(3)
                                }
                            }
                            .overlay(alignment: .bottom) {
                                if !inCart {
                                    Text("KEEP")
                                        .font(.system(size: 9, weight: .bold))
                                        .padding(.horizontal, 4)
                                        .background(.green, in: Capsule())
                                        .foregroundStyle(.white)
                                        .padding(3)
                                }
                            }
                            .contextMenu {
                                if inCart {
                                    Button("Keep This Photo Instead", systemImage: "checkmark") {
                                        model.removeFromCart(id)
                                    }
                                }
                            } preview: {
                                AssetThumbnail(asset: model.asset(id), size: 320)
                                    .frame(width: 320, height: 320)
                            }
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}

private struct LargeItemRow: View {
    @Environment(AppModel.self) private var model
    let assetID: String

    var body: some View {
        let info = model.info(assetID)
        HStack(spacing: 12) {
            AssetThumbnail(asset: model.asset(assetID), size: 56)
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .favoriteMarker(model.isFavorite(assetID), deleting: true)
                .overlay(alignment: .topLeading) {
                    if info?.isShared == true {
                        Image(systemName: "person.2.fill")
                            .font(.caption2)
                            .foregroundStyle(.white)
                            .shadow(radius: 1)
                            .padding(3)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if info?.isVideo == true {
                        Image(systemName: "video.fill")
                            .font(.caption2)
                            .foregroundStyle(.white)
                            .shadow(radius: 1)
                            .padding(3)
                    }
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(Format.bytes(model.size(assetID), estimated: model.isSizeEstimated(assetID)))
                    .font(.headline)
                    .monospacedDigit()
                if let info {
                    Text(info.date.formatted(date: .abbreviated, time: .shortened)
                         + (info.isVideo ? " · \(Format.duration(info.duration))" : ""))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .contextMenu {
            Button("Keep This Item Instead", systemImage: "checkmark") { model.undoLarge(assetID) }
        } preview: {
            AssetThumbnail(asset: model.asset(assetID), size: 320)
                .frame(width: 320, height: 320)
        }
    }
}

private extension View {
    /// A heart on a favorite's thumbnail; a pink border too if it's being deleted.
    func favoriteMarker(_ favorite: Bool, deleting: Bool) -> some View {
        overlay {
            if favorite && deleting {
                RoundedRectangle(cornerRadius: 8).strokeBorder(.pink, lineWidth: 2.5)
            }
        }
        .overlay(alignment: .bottomLeading) {
            if favorite {
                Image(systemName: "heart.fill")
                    .font(.caption2)
                    .foregroundStyle(.pink)
                    .shadow(color: .black.opacity(0.4), radius: 1)
                    .padding(4)
                    .accessibilityLabel("Favorite")
            }
        }
    }
}

struct DoneView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 72))
                .foregroundStyle(.green)
            if let result = model.lastDeletion {
                Text("\(Format.plural(result.count, "item")) moved to Recently Deleted")
                    .font(.title2.bold())
                Text("\(Format.bytes(result.bytes)) will be freed when Recently Deleted is emptied: after 30 days, or right away if you empty it in Photos.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                model.path = []
            } label: {
                Text("Back to Home").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .navigationBarBackButtonHidden()
    }
}
