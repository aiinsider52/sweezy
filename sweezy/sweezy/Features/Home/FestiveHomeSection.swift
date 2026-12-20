import SwiftUI

/// Christmas markets from the events API for the user's country, loaded once per country.
@MainActor
final class FestiveMarketsModel: ObservableObject {
    @Published private(set) var markets: [EventListing] = []
    /// All markets found, before the carousel keeps the first dozen.
    @Published private(set) var total = 0
    private var loadedCountry: String?

    func load(countryCode: String) async {
        guard loadedCountry != countryCode || markets.isEmpty else { return }
        var events: [EventListing] = []
        var page = 1
        // The market list is short; a few pages cover every country.
        while page <= 5 {
            guard let result = try? await APIClient.fetchEvents(page: page) else { break }
            events += result.items
            if page >= result.pages { break }
            page += 1
        }
        guard !events.isEmpty else { return }
        let found = FestiveSeason.christmasMarkets(in: events)
        markets = Array(found.prefix(12))
        total = found.count
        loadedCountry = countryCode
    }
}

/// Lets the home screen open the market tab straight on its events list.
enum MarketModeRouter {
    static var opensEvents = false
}

/// "До Нового року · 11 днів" on an ink plate; on 1–7 January it wishes a happy new year instead.
struct FestiveCountdownPlate: View {
    var now = Date()

    var body: some View {
        let days = FestiveSeason.daysUntilNewYear(from: now)
        HStack(spacing: 12) {
            Image(systemName: "snowflake")
                .font(.system(size: 19, weight: .semibold))
                .foregroundColor(JourneyVisual.lime)
                .accessibilityHidden(true)
            if days > 0 {
                Text("festive.countdown.title".localized)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                Spacer(minLength: 8)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("\(days)")
                        .font(.system(size: 22, weight: .heavy).monospacedDigit())
                        .foregroundColor(JourneyVisual.lime)
                    Text(FestiveSeason.daysWord(days))
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.white)
                }
            } else {
                Text("festive.countdown.happy_new_year".localized(with: "\(FestiveSeason.newYear(for: now))"))
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.white)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 54)
        .background(Theme.Colors.ink, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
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

    /// The event photo over the illustrated fallback; the photo credit shows only once the photo itself is on screen.
    private var cover: some View {
        ZStack(alignment: .bottomLeading) {
            FittedAssetImage(name: EventCoverImage.fallbackName(for: event), height: Self.coverHeight)
            if let url = event.imageURL {
                AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.25))) { phase in
                    if let image = phase.image {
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
                        .transition(.opacity)
                    }
                }
            }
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
