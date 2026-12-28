import SwiftUI

/// Christmas markets from the events API for the user's country. Home, the market tab and the map share one list,
/// so switching between them neither downloads it again nor makes the section pop in late.
@MainActor
final class FestiveMarketsModel: ObservableObject {
    static let shared = FestiveMarketsModel()
    private static let freshFor: TimeInterval = 15 * 60

    @Published private(set) var markets: [EventListing] = []
    /// All markets found, before the carousel keeps the first dozen.
    @Published private(set) var total = 0
    /// Every market found, for the map.
    @Published private(set) var all: [EventListing] = []
    /// Every event fetched, for the "holidays nearby" collection on the market tab.
    @Published private(set) var events: [EventListing] = []
    private var loadedCountry: String?
    private var loadedAt: Date?
    private var running: (country: String, task: Task<Void, Never>)?

    func load(countryCode: String) async {
        if loadedCountry == countryCode, !markets.isEmpty, let loadedAt, Date().timeIntervalSince(loadedAt) < Self.freshFor { return }
        if let running, running.country == countryCode { return await running.task.value }
        running?.task.cancel()
        if let loadedCountry, loadedCountry != countryCode {
            events = []; markets = []; all = []; total = 0
            self.loadedCountry = nil
        }
        // A task of its own: leaving the tab must not cut the list off half way.
        let task = Task { await fetch(countryCode: countryCode) }
        running = (countryCode, task)
        await task.value
        if running?.task == task { running = nil }
    }

    private func fetch(countryCode: String) async {
        var events: [EventListing] = []
        var page = 1
        var isComplete = false
        // The market list is short; a few pages cover every country.
        while page <= 5 {
            guard let result = try? await APIClient.fetchEvents(page: page) else { break }
            events += result.items
            isComplete = page >= result.pages || page == 5
            if isComplete { break }
            page += 1
        }
        guard !events.isEmpty, !Task.isCancelled else { return }
        self.events = events
        let found = FestiveSeason.christmasMarkets(in: events)
        markets = Array(found.prefix(12))
        all = found
        total = found.count
        loadedCountry = countryCode
        // A list cut short by the network is shown, but asked for again on the next visit.
        loadedAt = isComplete ? Date() : nil
    }
}

/// Lets the home screen open the market tab straight on its events list.
enum MarketModeRouter {
    static var opensEvents = false

    /// Opens the events list, whether or not the market is already on screen.
    static func requestEvents() {
        opensEvents = true
        NotificationCenter.default.post(name: .marketEventsRequested, object: nil)
    }
}

extension Notification.Name {
    static let marketEventsRequested = Notification.Name("MarketEventsRequested")
}

/// "11 днів до 2027" as a lime sticker on the home picture; on 1–7 January it wishes a happy new year.
struct FestiveCountdownChip: View {
    var now = Date()

    var body: some View {
        let days = FestiveSeason.daysUntilNewYear(from: now)
        let year = FestiveSeason.newYear(for: now)
        HStack(spacing: 6) {
            Image(systemName: "snowflake")
                .font(.system(size: 12, weight: .bold))
                .accessibilityHidden(true)
            if days > 0 {
                Text("festive.countdown.chip".localized(with: "\(days)", FestiveSeason.daysWord(days), "\(year)"))
            } else {
                Text("festive.countdown.happy_new_year".localized(with: "\(year)"))
            }
        }
        .font(.system(size: 13, weight: .heavy).monospacedDigit())
        .foregroundColor(.black)
        .lineLimit(1)
        .padding(.horizontal, 11)
        .frame(height: 30)
        .background(JourneyVisual.lime, in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home.festive.countdown")
    }
}

/// One market in the home carousel: photo (or the illustrated fallback), "until" chip, title, city and entry.
struct FestiveMarketCard: View {
    let event: EventListing
    static let width: CGFloat = 250
    static let coverHeight: CGFloat = 160

    private var locale: Locale { AppLanguage.current.locale }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            cover
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(alignment: .topLeading) {
                    if let end = event.endsAt {
                        Text("festive.markets.until".localized(with: end.formatted(.dateTime.day().month(.abbreviated).locale(locale))))
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.black)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(JourneyVisual.lime, in: Capsule())
                            .padding(10)
                    }
                }
            Text(event.title)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(JourneyVisual.primaryText)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Text(placeLine)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(JourneyVisual.secondaryText)
                .lineLimit(1)
        }
        .frame(width: Self.width, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// The event photo, or the illustrated city when there is none; the credit shows only on the photo itself.
    private var cover: some View {
        CachedAsyncImage(url: event.imageURL, showsPlaceholderWhileLoading: false) { image in
            ZStack(alignment: .bottomLeading) {
                image
                    .resizable()
                    .scaledToFill()
                    .frame(width: Self.width, height: Self.coverHeight)
                    .clipped()
                if let credit = event.imageCredit {
                    Text("journey.event.photo_credit".localized(with: credit))
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .padding(.top, 14)
                        .padding(.bottom, 6)
                        .frame(width: Self.width, alignment: .leading)
                        .background(LinearGradient(colors: [.black.opacity(0), .black.opacity(0.55)], startPoint: .top, endPoint: .bottom))
                }
            }
        } placeholder: {
            FittedAssetImage(name: EventCoverImage.fallbackName(for: event), height: Self.coverHeight, alignment: .top)
        }
        .frame(width: Self.width, height: Self.coverHeight)
        .clipped()
        .accessibilityHidden(true)
    }

    private var placeLine: String {
        let entry = event.isFree ? "festive.markets.free".localized : (event.priceInfo ?? "")
        return [event.city, entry].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
