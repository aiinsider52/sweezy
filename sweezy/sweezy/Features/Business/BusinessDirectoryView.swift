import SwiftUI

@MainActor
final class BusinessDirectoryModel: ObservableObject {
    @Published var query = BusinessProAPI.DirectoryQuery()
    @Published private(set) var items: [BusinessSummary] = []
    @Published private(set) var offers: [BusinessOffer] = []
    @Published private(set) var total = 0
    @Published private(set) var isLoading = false
    @Published private(set) var loadFailed = false
    /// Set while the copy on the phone is shown, because the server did not answer.
    @Published private(set) var copyDate: Date?
    private var loadedQuery: BusinessProAPI.DirectoryQuery?
    /// When the list last came from the server.
    private(set) var loadedAt: Date?
    private var searchTask: Task<Void, Never>?

    var hasLoaded: Bool { loadedQuery != nil }

    func loadIfNeeded() async {
        guard loadedQuery == nil else { return }
        await load()
    }

    func load() async {
        isLoading = true
        let current = query
        // An older question that ends now must not stop the wait for the newer one.
        defer { if current == query { isLoading = false } }
        let country = current.country ?? APIClient.countryCode
        do {
            async let page = BusinessProAPI.directory(current)
            async let feed = BusinessProAPI.offersFeed()
            let result = try await page
            let fresh = try? await feed
            // Another filter was tapped in the meantime, and its answer may be here already.
            guard current == query else { return }
            items = result.items
            total = result.total
            offers = fresh ?? offers
            copyDate = nil
            loadedQuery = current
            loadedAt = Date()
            loadFailed = false
            if current == BusinessProAPI.DirectoryQuery() {
                let copy = BusinessDirectoryCopy(items: items, total: total, offers: offers)
                Task.detached(priority: .utility) { BusinessDirectoryCopy.write(copy, country: country) }
            }
        } catch {
            guard !Task.isCancelled, (error as? URLError)?.code != .cancelled, current == query else { return }
            if let stored = await Task.detached(operation: { BusinessDirectoryCopy.read(country: country) }).value, current == query {
                items = stored.copy.matching(current)
                total = items.count
                offers = stored.copy.currentOffers()
                copyDate = stored.savedAt
            }
            loadFailed = items.isEmpty
        }
    }

    func apply(_ change: (inout BusinessProAPI.DirectoryQuery) -> Void) {
        change(&query)
        Task { await load() }
    }

    /// Debounces typing in the shared marketplace search field.
    func searchChanged() {
        searchTask?.cancel()
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            await load()
        }
    }
}

/// Business catalog shown as a marketplace mode: kinds, categories, offers and the ranked directory.
struct BusinessDirectoryContent: View {
    @ObservedObject var model: BusinessDirectoryModel
    let openBusiness: (String) -> Void
    let openOwnerHub: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            kindSelector
            filterRow
            categoryRail
            if !model.offers.isEmpty { offersRail }
            ownerInvite
            results
        }
        .task { await model.loadIfNeeded() }
    }

    private var kindSelector: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                BusinessFilterChip(title: "common.all".localized, icon: "square.grid.2x2.fill", selected: model.query.kind == nil) {
                    model.apply { $0.kind = nil }
                }
                ForEach(BusinessKind.allCases) { kind in
                    BusinessFilterChip(title: kind.title, icon: kind.icon, selected: model.query.kind == kind) {
                        model.apply { $0.kind = $0.kind == kind ? nil : kind }
                    }
                }
            }
        }
        .scrollClipDisabled()
    }

    private var filterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                BusinessFilterChip(title: "business.filter.ukrainian".localized, icon: "bubble.left.and.text.bubble.right.fill", selected: model.query.ukrainianOnly) {
                    model.apply { $0.ukrainianOnly.toggle() }
                }
                BusinessFilterChip(title: "business.filter.verified".localized, icon: "checkmark.seal.fill", selected: model.query.verifiedOnly) {
                    model.apply { $0.verifiedOnly.toggle() }
                }
            }
        }
        .scrollClipDisabled()
    }

    private var categoryRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(BusinessCategory.allCases.filter { $0 != .other }) { category in
                    let selected = model.query.category == category
                    Button {
                        model.apply { $0.category = selected ? nil : category }
                    } label: {
                        VStack(spacing: 8) {
                            JourneyCategoryIcon(symbol: category.icon, swatch: category.swatch, size: 38, selected: selected)
                            Text(category.title)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(selected ? JourneyVisual.primaryText : JourneyVisual.secondaryText)
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                        }
                        .frame(width: 82, height: 88)
                        .background(selected ? JourneyVisual.lime.opacity(0.18) : JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(selected ? JourneyVisual.lime : JourneyVisual.softBorder, lineWidth: selected ? 1.5 : 1))
                    }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.96, hapticStyle: .light))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .scrollClipDisabled()
    }

    private var offersRail: some View {
        VStack(alignment: .leading, spacing: 10) {
            BusinessSectionHeader(title: "business.offers.title".localized, trailing: "business.offers.subtitle".localized)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(model.offers.prefix(12)) { offer in
                        Button {
                            BusinessProAPI.track(.offer, businessID: offer.businessUserID)
                            openBusiness(offer.businessUserID)
                        } label: {
                            BusinessOfferTicket(offer: offer, businessName: offer.business?.displayName, compact: true)
                                .frame(width: 290)
                        }
                        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
                    }
                }
            }
            .scrollClipDisabled()
        }
    }

    private var ownerInvite: some View {
        Button(action: openOwnerHub) {
            HStack(spacing: 14) {
                SweezyCompanion(pose: .people, size: 70)
                VStack(alignment: .leading, spacing: 4) {
                    Text("business.invite.title".localized)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(JourneyVisual.primaryText)
                    Text("business.invite.subtitle".localized)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(JourneyVisual.secondaryText)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.right")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 40, height: 40)
                    .background(JourneyVisual.lime, in: Circle())
            }
            .padding(14)
            .businessCard(stroke: JourneyVisual.lime.opacity(0.45))
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
        .accessibilityIdentifier("business.invite")
    }

    @ViewBuilder
    private var results: some View {
        if let date = model.copyDate, !model.items.isEmpty { BusinessCopyNote(date: date) }
        if model.isLoading && model.items.isEmpty {
            SkeletonList(rows: 3)
        } else if model.items.isEmpty {
            MascotEmptyState(
                title: model.loadFailed ? "business.directory.error_title".localized : "business.directory.empty_title".localized,
                subtitle: model.loadFailed ? "business.directory.error_subtitle".localized : "business.directory.empty_subtitle".localized,
                actionTitle: model.loadFailed ? "common.retry".localized : "business.invite.cta".localized,
                spot: model.loadFailed ? .offline : .noResults,
                action: model.loadFailed ? { Task { await model.load() } } : openOwnerHub
            )
        } else {
            BusinessSectionHeader(
                title: "business.directory.title".localized,
                trailing: "business.directory.count".localized(with: model.total)
            )
            LazyVStack(spacing: 12) {
                ForEach(model.items) { business in
                    BusinessDirectoryCard(business: business) { openBusiness(business.userID) }
                }
            }
            if model.items.contains(where: \.isSponsored) {
                Text("business.sponsored.explainer".localized)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(JourneyVisual.secondaryText)
            }
        }
    }
}

/// Says from when a page is that is shown without a connection.
struct BusinessCopyNote: View {
    let date: Date

    private var time: String {
        let style = Date.FormatStyle(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .shortened, locale: AppLanguage.current.locale)
        return date.formatted(style)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "wifi.slash").font(.subheadline.weight(.bold)).accessibilityHidden(true)
            Text("jobs.state.offline".localized(with: time)).font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(JourneyVisual.primaryText)
        .padding(14)
        .background(JourneyVisual.lime.opacity(0.14), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("business.copy")
    }
}

struct BusinessFilterChip: View {
    let title: String
    var icon: String?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: 12, weight: .bold)) }
                Text(title)
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(selected ? Color.black : JourneyVisual.secondaryText)
            .padding(.horizontal, 13)
            .frame(minHeight: Theme.Layout.minimumTouchTarget)
            .background(selected ? JourneyVisual.lime : JourneyVisual.softSurface, in: Capsule())
            .overlay(Capsule().stroke(selected ? Color.clear : JourneyVisual.softBorder, lineWidth: 1))
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
