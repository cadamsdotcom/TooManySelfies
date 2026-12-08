import SwiftUI

/// The "checkout": every pending deletion, reviewable and editable, applied as one batch.
/// Each group or large item has a checkbox (checked by default); only checked ones are deleted,
/// and unchecked ones stay in the cart.
struct CheckoutView: View {
    @Environment(AppModel.self) private var model
    @State private var working = false
    @State private var confirmClear = false
    /// Why the last deletion failed, for the alert.
    @State private var failure: String?
    // Unchecked rows are tracked (not checked ones), so anything new defaults to checked.
    @State private var uncheckedDecisions: Set<String> = []
    @State private var uncheckedLarge: Set<String> = []

    var body: some View {
        let cart = model.state.cart
        let decisionIDs = model.cartDecisionIDs()
        let large = cart.filter { $0.source == .large }
        let selected = cart.filter(isChecked).map(\.assetID)
        let allChecked = selected.count == cart.count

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
                        summary(selected: selected, cartCount: cart.count, allChecked: allChecked,
                                groups: decisionIDs.count, large: large.count)
                    }

                    if !decisionIDs.isEmpty {
                        Section("Similar groups") {
                            ForEach(decisionIDs, id: \.self) { decisionID in
                                checkRow(checked: !uncheckedDecisions.contains(decisionID)) {
                                    uncheckedDecisions.formSymmetricDifference([decisionID])
                                } content: {
                                    // A tap anywhere (thumbnails included) opens the group.
                                    HStack {
                                        CheckoutGroupRow(decisionID: decisionID)
                                        // Matches the arrow on the NavigationLink rows below.
                                        Image(systemName: "chevron.right")
                                            .font(.footnote.weight(.semibold))
                                            .foregroundStyle(.tertiary)
                                    }
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            if let groupID = model.groupID(forDecision: decisionID) {
                                                model.path.append(.similar(start: groupID))
                                            }
                                        }
                                }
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
                                checkRow(checked: !uncheckedLarge.contains(item.assetID)) {
                                    uncheckedLarge.formSymmetricDifference([item.assetID])
                                } content: {
                                    NavigationLink(value: Route.large(start: item.assetID)) {
                                        LargeItemRow(assetID: item.assetID)
                                    }
                                }
                                .swipeActions {
                                    Button("Keep") { model.markLarge(item.assetID, delete: false) }
                                        .tint(.green)
                                }
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .safeAreaInset(edge: .bottom) { proceedBar(selected: selected) }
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
        .confirmationDialog("Clear this list?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear List", role: .destructive) { model.clearCart() }
        } message: {
            Text("Everything goes back to “to review”. Nothing is deleted.")
        }
        .alert("Couldn’t delete", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("\(failure ?? "") Nothing was deleted.")
        }
    }

    private func isChecked(_ item: CartItem) -> Bool {
        if let d = item.decisionID { return !uncheckedDecisions.contains(d) }
        return !uncheckedLarge.contains(item.assetID)
    }

    private func setAll(checked: Bool) {
        if checked {
            uncheckedDecisions = []
            uncheckedLarge = []
        } else {
            uncheckedDecisions = Set(model.state.cart.compactMap(\.decisionID))
            uncheckedLarge = Set(model.state.cart.filter { $0.decisionID == nil }.map(\.assetID))
        }
    }

    private func sizeText(_ ids: [String]) -> String {
        if model.cartSizeLoading { return "Loading size…" }
        let bytes = ids.reduce(Int64(0)) { $0 + model.size($1) }
        return Format.bytes(bytes, estimated: ids.contains { model.isSizeEstimated($0) })
    }

    @ViewBuilder
    private func summary(selected: [String], cartCount: Int, allChecked: Bool, groups: Int, large: Int) -> some View {
        let estimated = selected.filter { model.isSizeEstimated($0) }.count
        let shared = selected.filter { model.info($0)?.isShared == true }.count
        let favorites = selected.filter { model.isFavorite($0) }.count

        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(allChecked
                     ? "\(Format.plural(cartCount, "item")) · \(sizeText(selected))"
                     : "\(Format.number(selected.count)) of \(Format.plural(cartCount, "item")) · \(sizeText(selected))")
                    .font(.title3.bold())
                    .monospacedDigit()
                Spacer()
                Button(allChecked ? "Deselect All" : "Select All") {
                    setAll(checked: !allChecked)
                }
                .font(.subheadline)
                .buttonStyle(.borderless)
            }
            Text(summaryLine(groups: groups, large: large))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if estimated > 0 && !model.cartSizeLoading {
                Text("\(Format.plural(estimated, "size")) estimated (originals in iCloud).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if shared > 0 {
                Label(
                    "\(Format.plural(shared, "item")) from a Shared Library: deleting removes \(shared == 1 ? "it" : "them") for everyone.",
                    systemImage: "person.2"
                )
                .font(.caption)
                .foregroundStyle(.orange)
            }
            if favorites > 0 {
                HStack(alignment: .firstTextBaseline) {
                    Label("\(Format.plural(favorites, "favorite")) will be deleted.", systemImage: "heart.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.pink)
                    Spacer()
                    Button {
                        model.keepFavoritesInCart()
                    } label: {
                        Text("Keep \(favorites == 1 ? "It" : "Them")").tallerHitArea()
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderless)
                }
                .padding(.top, 2)
            }
            Text("Only checked items are deleted; unchecked ones stay here for later. Tap a row to review it again. Swipe a row to undo it.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 4)
        }
    }

    /// A row with a checkbox at its left. Unchecked rows are dimmed.
    private func checkRow<Content: View>(
        checked: Bool, toggle: @escaping () -> Void, @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: 4) {
            Button(action: toggle) {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(checked ? Color.red : Color.secondary)
                    // A full-size touch target; the narrower spacing keeps the row where it was.
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(checked ? "Will be deleted" : "Won't be deleted")
            .accessibilityAddTraits(checked ? .isSelected : [])
            content()
                .opacity(checked ? 1 : 0.45)
        }
    }

    private func proceedBar(selected: [String]) -> some View {
        VStack(spacing: 6) {
            Button {
                proceed(selected)
            } label: {
                Group {
                    if working {
                        ProgressView().tint(.white)
                    } else {
                        Text(model.cartSizeLoading
                            ? "Delete \(Format.plural(selected.count, "item"))"
                            : "Delete \(Format.plural(selected.count, "item")) (\(sizeText(selected)))")
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.large)
            .disabled(working || selected.isEmpty)
            Text("Items go to Recently Deleted and can be recovered for 30 days.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding()
        .background(.bar)
    }

    private func proceed(_ ids: [String]) {
        working = true
        Task {
            let outcome = await model.checkout(ids)
            working = false
            switch outcome {
            case .deleted: model.path = [.done]
            // They said no at the iOS prompt; nothing to tell them.
            case .cancelled: break
            case .failed(let reason): failure = reason
            }
        }
    }

    private func summaryLine(groups: Int, large: Int) -> String {
        var parts: [String] = []
        if groups > 0 { parts.append("From \(Format.plural(groups, "similar group"))") }
        if large > 0 { parts.append("\(Format.plural(large, "large item"))") }
        return parts.joined(separator: " · ")
    }
}

private struct CheckoutGroupRow: View {
    @Environment(AppModel.self) private var model
    @ScaledMetric(relativeTo: .caption2) private var keepLabelSize: CGFloat = 9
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

            // A fixed row, not a scroller: a sideways swipe anywhere reveals "Undo Group".
            // The whole group is a tap away.
            let shown = Array(members.prefix(Self.shownCount))
            let extra = members.count - shown.count
            HStack(spacing: 6) {
                    ForEach(shown, id: \.self) { id in
                        let inCart = deleting.contains(id)
                        let favorite = model.isFavorite(id)
                        AssetThumbnail(asset: model.asset(id), size: 64)
                            .aspectRatio(1, contentMode: .fit)
                            .frame(maxWidth: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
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
                                        .font(.system(size: keepLabelSize, weight: .bold))
                                        .padding(.horizontal, 4)
                                        .background(.green, in: Capsule())
                                        .foregroundStyle(.white)
                                        .padding(3)
                                }
                            }
                    }
                    if extra > 0 {
                        Text("+\(extra)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
            }
        }
        .padding(.vertical, 4)
    }

    /// Thumbnails shown before "+N"; they shrink to fit a narrow phone.
    private static let shownCount = 4
}

private struct LargeItemRow: View {
    @Environment(AppModel.self) private var model
    let assetID: String

    var body: some View {
        let info = model.info(assetID)
        HStack(spacing: 12) {
            AssetThumbnail(asset: model.asset(assetID), size: 56)
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 6))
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
    }
}

private extension View {
    /// A heart on a favorite's thumbnail; a pink border too if it's being deleted.
    func favoriteMarker(_ favorite: Bool, deleting: Bool) -> some View {
        overlay {
            if favorite && deleting {
                RoundedRectangle(cornerRadius: 6).strokeBorder(.pink, lineWidth: 2.5)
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
                Text("\(Format.bytes(result.bytes, estimated: result.estimated)) will be freed when Recently Deleted is emptied: after 30 days, or right away if you empty it in Photos.")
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
