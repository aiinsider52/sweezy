import SwiftUI

/// The listings and events with a heart. They are kept on the phone, so the page opens without a connection.
struct MarketSavedView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var saved: SavedItemsService
    @State private var openedListing: ServiceListing?
    @State private var openedEvent: EventListing?
    @State private var isFillingIn = false

    private var missing: Int {
        saved.listingIDs.count + saved.eventIDs.count - saved.listings.count - saved.events.count
    }

    var body: some View {
        let services = saved.listings.filter { $0.listingType == .service }
        let items = saved.listings.filter { $0.listingType == .item }
        let now = Date()
        let ahead = saved.events.filter { !$0.isOver(now: now) }.sorted { ($0.startsAt ?? .distantFuture) < ($1.startsAt ?? .distantFuture) }
        let over = saved.events.filter { $0.isOver(now: now) }

        VStack(spacing: 0) {
            PostingHeader("market.saved.title".localized, closeIcon: "chevron.left", closeLabel: "common.back".localized) { dismiss() } trailing: { EmptyView() }
                .padding(.horizontal, Editorial.pagePadding)
                .padding(.bottom, 12)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 32) {
                    if missing > 0 { missingNote }
                    if saved.listings.isEmpty, saved.events.isEmpty {
                        if missing == 0 {
                            MascotEmptyState(
                                title: "market.saved.empty.title".localized,
                                subtitle: "market.saved.empty.text".localized,
                                actionTitle: "market.saved.empty.action".localized,
                                actionIdentifier: "marketplace.saved.browse",
                                spot: .savedEmpty
                            ) { dismiss() }
                        }
                    } else {
                        eventSection("journey.marketplace.mode.events", ahead)
                        listingSection("journey.marketplace.mode.services", services)
                        listingSection("journey.marketplace.mode.items", items)
                        eventSection("events.mine.past", over)
                    }
                }
                .padding(.horizontal, Editorial.pagePadding)
                .padding(.top, 8)
                .padding(.bottom, 40)
            }
        }
        .background(JourneyVisual.pageBackground.ignoresSafeArea())
        .tint(JourneyVisual.accentText)
        .interactiveSwipeBackEnabled()
        .task { await fillIn() }
        .fullScreenCover(item: $openedListing) { ListingDetailView(listingId: $0.id, initialListing: $0) }
        .sheet(item: $openedEvent) { event in
            EventDetailView(eventId: event.id, initialEvent: event)
                .presentationDetents([.large])
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("marketplace.saved.screen")
    }

    @ViewBuilder private func listingSection(_ title: String, _ listings: [ServiceListing]) -> some View {
        if !listings.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                EditorialSectionHeader(title: title.localized)
                MarketListingGrid(listings: listings, saved: saved) { openedListing = $0 }
            }
        }
    }

    @ViewBuilder private func eventSection(_ title: String, _ events: [EventListing]) -> some View {
        if !events.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                EditorialSectionHeader(title: title.localized)
                MarketEventRows(events: events, saved: saved) { openedEvent = $0 }
            }
        }
    }

    /// Hearts from an older version of the app, which kept no copies.
    private var missingNote: some View {
        HStack(spacing: 12) {
            if isFillingIn { ProgressView() }
            Text((isFillingIn ? "market.saved.loading" : "market.saved.missing").localized)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(JourneyVisual.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if !isFillingIn {
                Button("common.retry".localized) { Task { await fillIn() } }
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .frame(minHeight: 44)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func fillIn() async {
        guard missing > 0, !isFillingIn else { return }
        isFillingIn = true
        await saved.fillIn()
        isFillingIn = false
    }
}

/// On the page of a listing or an event that could not be loaded again: what is on it may be old.
struct MarketCopyNote: View {
    /// The server says it is not there anymore.
    let isGone: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: isGone ? "archivebox.fill" : "wifi.slash")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(.orange)
            Text((isGone ? "market.copy.gone" : "market.copy.offline").localized)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(JourneyVisual.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("market.copy_note")
    }
}
