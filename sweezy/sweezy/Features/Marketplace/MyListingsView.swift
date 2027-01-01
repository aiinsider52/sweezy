import SwiftUI

struct MyListingsView: View {
    var onListingsChanged: (() -> Void)?
    /// Set when the list was opened from the form for a new listing: a new one then means going back to it.
    var onCreate: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var sessionManager: SessionManager
    @StateObject private var subscription = SubscriptionManager.shared
    @State private var listings: [ServiceListing]
    @State private var workspaces: [BusinessWorkspace] = []
    @State private var isLoading: Bool
    @State private var hasFailed = false
    @State private var status: ListingStatus?
    @State private var asksWhatToCreate = false
    @State private var newListing: ListingType?
    @State private var errorMessage: String?
    @State private var selectedListing: ServiceListing?
    @State private var listingToEdit: ServiceListing?
    @State private var listingToDelete: ServiceListing?
    @State private var selectedWorkspace: BusinessWorkspace?
    @State private var showPaywall = false
    @State private var showProDashboard = false
    private let isSample: Bool

    /// `sample` shows these listings and asks the server for nothing.
    init(onListingsChanged: (() -> Void)? = nil, onCreate: (() -> Void)? = nil, sample: [ServiceListing]? = nil) {
        self.onListingsChanged = onListingsChanged
        self.onCreate = onCreate
        isSample = sample != nil
        _listings = State(initialValue: sample ?? [])
        _isLoading = State(initialValue: sample == nil)
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    PostingHeader("marketplace.my_listings".localized, closeLabel: "common.close".localized, onClose: { dismiss() }) {
                        PostingCircleButton("plus", label: "marketplace.create_title".localized, action: create)
                            .accessibilityIdentifier("listings.mine.create")
                    }
                    if showsPro || workspaces.contains(where: { $0.role != "owner" }) { cabinet }
                    content
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 36)
            }
            .refreshable { await loadListings() }
            .background(JourneyPageBackground(isCalm: true))
            .toolbar(.hidden, for: .navigationBar)
            .task { await loadListings() }
            .confirmationDialog("marketplace.mine.what".localized, isPresented: $asksWhatToCreate, titleVisibility: .visible) {
                Button("marketplace.mine.offer_service".localized) { newListing = .service }
                Button("marketplace.create_item_title".localized) { newListing = .item }
                Button("common.cancel".localized, role: .cancel) {}
            }
            .fullScreenCover(item: $selectedListing) { listing in
                ListingDetailView(listingId: listing.id, initialListing: listing)
            }
            .sheet(item: $listingToEdit) { listing in
                EditListingView(listing: listing) { updated in
                    replaceListing(updated)
                    onListingsChanged?()
                }
            }
            .sheet(item: $newListing) { type in
                CreateListingView(listingType: type, onCreated: {
                    onListingsChanged?()
                    Task { await loadListings() }
                })
            }
            .fullScreenCover(isPresented: $showProDashboard) {
                MarketplaceProDashboardView(dashboard: nil, listings: listings) { replaceListing($0) }
            }
            .fullScreenCover(item: $selectedWorkspace) { workspace in
                MarketplaceProDashboardView(dashboard: nil, listings: [], workspace: workspace) { _ in }
            }
            .fullScreenCover(isPresented: $showPaywall) { SubscriptionView(source: .marketplace) }
            .alert("marketplace.delete_title".localized, isPresented: .init(
                get: { listingToDelete != nil },
                set: { if !$0 { listingToDelete = nil } }
            )) {
                Button("common.cancel".localized, role: .cancel) { listingToDelete = nil }
                Button("common.delete".localized, role: .destructive) {
                    guard let listingToDelete else { return }
                    Task { await deleteListing(listingToDelete) }
                }
            } message: {
                Text([listingToDelete?.title, "marketplace.delete_message".localized].compactMap(\.self).joined(separator: "\n"))
            }
            .alert("marketplace.error_title".localized, isPresented: .init(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("common.ok".localized) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    // MARK: - Business

    private var showsPro: Bool { Sales.isOpen || subscription.isPremium }

    /// The way to one's own business page, and to the teams one works with.
    private var cabinet: some View {
        let teams = workspaces.filter { $0.role != "owner" }
        return VStack(alignment: .leading, spacing: 0) {
            if showsPro {
                cabinetRow(
                    icon: "chart.line.uptrend.xyaxis",
                    title: "Marketplace Pro",
                    subtitle: "Перегляди · клієнти · просування · швидкі відповіді".localized,
                    isPro: true
                ) {
                    if subscription.isPremium { showProDashboard = true } else { showPaywall = true }
                }
            }
            ForEach(teams) { team in
                if showsPro || team.id != teams.first?.id { PostingDivider() }
                cabinetRow(
                    icon: "person.3.fill",
                    title: team.displayName,
                    subtitle: "%@ · заявки та календар".localized(with: team.role.capitalized)
                ) {
                    selectedWorkspace = team
                }
            }
        }
        .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(JourneyVisual.softBorder))
    }

    private func cabinetRow(
        icon: String, title: String, subtitle: String, isPro: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.black)
                    .frame(width: 42, height: 42)
                    .background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        Text(title)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(JourneyVisual.primaryText)
                            .lineLimit(1)
                        if isPro, !subscription.isPremium {
                            Text(verbatim: "PLUS")
                                .font(.system(size: 10, weight: .black))
                                .foregroundColor(JourneyVisual.pageBackground)
                                .padding(.horizontal, 7)
                                .frame(height: 18)
                                .background(JourneyVisual.primaryText, in: Capsule())
                        }
                    }
                    Text(subtitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(JourneyVisual.secondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(JourneyVisual.secondaryText)
            }
            .padding(12)
            .contentShape(Rectangle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.985, hapticStyle: .light))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    // MARK: - Content

    @ViewBuilder private var content: some View {
        if isLoading {
            PostedTicketsPlaceholder()
        } else if listings.isEmpty, hasFailed {
            MascotEmptyState(
                title: "marketplace.mine.failed".localized,
                actionTitle: "common.retry".localized,
                action: { Task { await loadListings() } }
            )
        } else if listings.isEmpty {
            MascotEmptyState(
                title: "marketplace.my_empty_title".localized,
                subtitle: "marketplace.my_empty_subtitle".localized,
                actionTitle: "marketplace.mine.create".localized,
                actionIdentifier: "listings.mine.first",
                spot: .noOffers,
                action: create
            )
        } else {
            PostedStatusFilter(statuses: listings.map(\.status), selected: $status)
            let shown = listings.filter { status == nil || $0.status == status }
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(shown) { listing in
                    MyListingTicket(
                        listing: listing,
                        isLead: listing.id == shown.first?.id,
                        onOpen: { selectedListing = listing },
                        onEdit: { listingToEdit = listing },
                        onDelete: { listingToDelete = listing }
                    )
                    .transition(.scale(scale: 0.94).combined(with: .opacity))
                }
            }
        }
    }

    // MARK: - Actions

    private func create() {
        if let onCreate { onCreate() } else { asksWhatToCreate = true }
    }

    private func loadListings() async {
        guard !isSample else { return }
        do {
            let loaded = try await APIClient.fetchMyListings()
            hasFailed = false
            show(loaded)
            isLoading = false
            // The tickets do not wait for the teams.
            let teams = (try? await BusinessProAPI.workspaces()) ?? workspaces
            withAnimation(.easeOut(duration: 0.25)) { workspaces = teams }
        } catch where error is CancellationError || (error as? URLError)?.code == .cancelled {
            return
        } catch {
            hasFailed = true
            if (error as NSError).code == 401 {
                sessionManager.signOut()
                errorMessage = "auth.session_expired".localized
            } else if !listings.isEmpty {
                // With nothing on the page yet, the page itself says so.
                errorMessage = error.localizedDescription
            }
        }
        isLoading = false
    }

    private func deleteListing(_ listing: ServiceListing) async {
        do {
            if !isSample { try await APIClient.deleteListing(id: listing.id) }
            show(listings.filter { $0.id != listing.id })
            listingToDelete = nil
            onListingsChanged?()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func replaceListing(_ updated: ServiceListing) {
        show(listings.map { $0.id == updated.id ? updated : $0 })
    }

    private func show(_ new: [ServiceListing]) {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) {
            listings = new
            if let status, !new.contains(where: { $0.status == status }) { self.status = nil }
        }
    }
}

// MARK: - Ticket

private struct MyListingTicket: View {
    let listing: ServiceListing
    /// The newest one gets the larger picture.
    let isLead: Bool
    let onOpen: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        let draft = ListingDraft(listing: listing)
        PostedTicket(
            title: listing.title,
            place: listing.categoryDisplayName,
            placeIcon: listing.categoryIcon,
            status: listing.status,
            views: listing.viewCount,
            rejectionReason: listing.rejectionReason,
            isLead: isLead,
            identifier: ("listings.mine", listing.id),
            onOpen: onOpen,
            onEdit: onEdit,
            onDelete: onDelete
        ) {
            ListingCover(listing: listing, photo: draft.photos.first)
        } stub: {
            ListingTicketStub(
                price: draft.priceTag,
                isPriced: draft.isPriced,
                notes: draft.priceNotes,
                country: ResidenceCountry(rawValue: listing.countryCode) ?? .switzerland,
                region: listing.subdivisionCode
            )
        }
    }
}
