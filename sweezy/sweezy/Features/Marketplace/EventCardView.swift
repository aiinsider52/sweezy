import SwiftUI

/// Light event card for the timeline lists: photo with a calendar leaf, then time, title,
/// place, organiser and a price pill (lime when it is free).
struct EventCardView: View {
    @Environment(\.locale) private var locale

    let event: EventListing

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            cover

            VStack(alignment: .leading, spacing: 6) {
                if event.isPromoted {
                    PromotedEventBadge(onDark: false)
                } else {
                    EditorialKicker(text: scheduleText)
                }

                Text(event.title)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                Label(locationText, systemImage: "mappin.and.ellipse")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .lineLimit(1)

                Spacer(minLength: 0)

                HStack(spacing: 8) {
                    Text(priceText)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(event.isFree ? .black : JourneyVisual.primaryText)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(event.isFree ? JourneyVisual.lime : JourneyVisual.softSurface, in: Capsule())

                    HStack(spacing: 4) {
                        Text(event.organizerName)
                            .lineLimit(1)
                        if event.isVerified {
                            Image(systemName: "checkmark.seal.fill")
                                .foregroundColor(JourneyVisual.accentStrong)
                        }
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)

                    Spacer(minLength: 4)

                    Text("journey.event.views_count".localized(with: event.viewCount))
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundColor(JourneyVisual.secondaryText)
                        .lineLimit(1)
                }
            }
            .padding(.vertical, 2)
        }
        .padding(10)
        .frame(minHeight: 140)
        .background(Theme.Colors.card)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(JourneyVisual.softBorder, lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
    }

    private var cover: some View {
        Color.clear
            .frame(width: 104, height: 120)
            .overlay {
                Image(eventCoverImageName)
                    .resizable()
                    .scaledToFill()
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(alignment: .topLeading) {
                VStack(spacing: 0) {
                    Text(monthText)
                        .font(.system(size: 10, weight: .heavy))
                        .tracking(0.5)
                        .foregroundColor(JourneyVisual.kicker)
                    Text(dayText)
                        .font(.system(size: 20, weight: .black).monospacedDigit())
                        .foregroundColor(JourneyVisual.primaryText)
                }
                .frame(width: 46, height: 50)
                .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .shadow(color: .black.opacity(0.14), radius: 6, y: 2)
                .padding(8)
            }
            .accessibilityHidden(true)
    }

    private var startDate: Date {
        event.startsAt ?? Date()
    }

    /// A market or festival that already opened and runs for more than a day.
    private var runningUntil: Date? {
        guard let end = event.endsAt, let start = event.startsAt else { return nil }
        let now = Date()
        guard start <= now, end >= now,
              !Calendar.current.isDate(start, inSameDayAs: end) else { return nil }
        return end
    }

    /// The leaf shows today for a running event, the first day otherwise.
    private var leafDate: Date { runningUntil == nil ? startDate : Date() }

    private var dayText: String {
        leafDate.formatted(.dateTime.day().locale(locale))
    }

    private var monthText: String {
        leafDate.formatted(.dateTime.month(.abbreviated).locale(locale))
            .uppercased()
            .replacingOccurrences(of: ".", with: "")
    }

    private var scheduleText: String {
        if let end = runningUntil {
            let date = end.formatted(.dateTime.day().month(.abbreviated).locale(locale))
            return "journey.event.running_until".localized(with: date)
        }
        let day = startDate.formatted(.dateTime.weekday(.abbreviated).locale(locale))
        let time = startDate.formatted(.dateTime.hour().minute().locale(locale))
        return "\(day), \(time)"
    }

    private var locationText: String {
        if let venue = event.venueName, !venue.isEmpty {
            return "\(venue), \(event.city)"
        }
        return event.city.isEmpty ? event.canton : event.city
    }

    private var priceText: String {
        if event.isFree { return "journey.marketplace.free".localized }
        if let price = event.priceInfo, !price.isEmpty { return price }
        return "journey.event.ticket".localized
    }

    private var eventCoverImageName: String {
        switch event.category {
        case .community, .career: return "cityhub-zurich-viadukt"
        case .kids, .sports: return "cityhub-zurich-lake"
        case .education, .language: return "cityhub-zurich-landesmuseum"
        case .legal, .health: return "cityhub-zurich-oldtown"
        case .culture: return "cityhub-zurich-opernhaus"
        case .other: return "cityhub-zurich-sechselaeutenplatz"
        }
    }
}
