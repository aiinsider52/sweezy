import SwiftUI

/// Public holidays for the user's canton or Land, next twelve months, grouped by month.
struct HolidaysView: View {
    @EnvironmentObject private var appContainer: AppContainer
    @State private var regionCode: String?

    private var country: ResidenceCountry {
        appContainer.userProfile?.country
            ?? ResidenceCountry(rawValue: APIClient.countryCode)
            ?? .switzerland
    }

    private var regions: [AdministrativeArea] { CountryCatalog.subdivisions(for: country) }

    private var selectedRegion: AdministrativeArea? {
        guard let regionCode else { return nil }
        return regions.first { $0.code == regionCode }
    }

    private var languageCode: String { AppLanguage.current.rawValue }

    private var holidays: [PublicHoliday] {
        let end = Calendar.current.date(byAdding: .month, value: 12, to: Date()) ?? Date()
        return HolidayCatalog.holidays(country: country, region: regionCode, includeSchoolOnly: true)
            .filter { $0.day <= end }
    }

    private var months: [(Date, [PublicHoliday])] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: holidays) {
            calendar.date(from: calendar.dateComponents([.year, .month], from: $0.day)) ?? $0.day
        }
        return grouped.keys.sorted().map { ($0, grouped[$0] ?? []) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                EditorialKicker(text: "holidays.kicker".localized)
                Text("holidays.title".localized)
                    .font(Editorial.display(30))
                    .foregroundColor(JourneyVisual.primaryText)
                    .padding(.top, 6)
                regionPicker
                    .padding(.top, 14)

                if let next = holidays.first(where: { $0.kind == .public }) {
                    nextCard(next)
                        .padding(.top, 18)
                }

                ForEach(months, id: \.0) { month, items in
                    Text(monthTitle(month))
                        .font(.system(size: 13, weight: .black))
                        .tracking(0.6)
                        .foregroundColor(JourneyVisual.secondaryText)
                        .padding(.top, 26)
                        .padding(.bottom, 4)
                    ForEach(items) { holiday in
                        row(holiday)
                    }
                }

                if holidays.isEmpty {
                    Text("holidays.empty".localized)
                        .font(.system(size: 15))
                        .foregroundColor(JourneyVisual.secondaryText)
                        .padding(.top, 24)
                }

                Text("holidays.disclaimer".localized(with: HolidayCatalog.sourceName))
                    .font(.system(size: 12))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .padding(.top, 28)
            }
            .padding(.horizontal, Editorial.pagePadding)
            .padding(.top, 8)
            .padding(.bottom, 120)
        }
        .background(JourneyVisual.pageBackground.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if regionCode == nil {
                regionCode = appContainer.userProfile?.administrativeAreaCode ?? country.defaultSubdivisionCode
            }
        }
        .accessibilityIdentifier("tools.holidays")
    }

    private var regionPicker: some View {
        Menu {
            ForEach(regions) { region in
                Button(region.name) { regionCode = region.code }
            }
        } label: {
            HStack(spacing: 8) {
                Text(country.flag)
                Text(selectedRegion?.name ?? "holidays.choose_region".localized)
                    .font(.system(size: 15, weight: .semibold))
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .bold))
            }
            .foregroundColor(JourneyVisual.primaryText)
            .padding(.horizontal, 14)
            .frame(minHeight: 40)
            .overlay(Capsule().stroke(JourneyVisual.softBorder, lineWidth: 1))
        }
        .accessibilityIdentifier("holidays.region")
    }

    private func nextCard(_ holiday: PublicHoliday) -> some View {
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: holiday.day).day ?? 0
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("holidays.next".localized.uppercased())
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.8)
                    .foregroundColor(.black.opacity(0.6))
                Text(holiday.displayName(languageCode: languageCode))
                    .font(.system(size: 20, weight: .heavy))
                    .foregroundColor(.black)
                Text(longDate(holiday.day))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.black.opacity(0.7))
            }
            Spacer()
            VStack(spacing: 0) {
                Text("\(max(0, days))")
                    .font(.system(size: 34, weight: .black).monospacedDigit())
                Text("holidays.days_short".localized)
                    .font(.system(size: 12, weight: .bold))
            }
            .foregroundColor(.black)
        }
        .padding(18)
        .background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func row(_ holiday: PublicHoliday) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 0) {
                    Text(dayNumber(holiday.day))
                        .font(.system(size: 22, weight: .black).monospacedDigit())
                    Text(weekday(holiday.day))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(JourneyVisual.secondaryText)
                }
                .frame(width: 40)
                .foregroundColor(JourneyVisual.primaryText)

                VStack(alignment: .leading, spacing: 3) {
                    Text(holiday.displayName(languageCode: languageCode))
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(JourneyVisual.primaryText)
                    if languageCode != "de" {
                        Text(holiday.localName)
                            .font(.system(size: 13))
                            .foregroundColor(JourneyVisual.secondaryText)
                    }
                    if let note = note(for: holiday) {
                        Text(note)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(JourneyVisual.primaryText)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(JourneyVisual.softSurface, in: Capsule())
                            .padding(.top, 2)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 12)
            Rectangle().fill(JourneyVisual.hairline).frame(height: 1)
        }
        .accessibilityElement(children: .combine)
    }

    private func note(for holiday: PublicHoliday) -> String? {
        switch holiday.kind {
        case .public:
            guard !holiday.isNationwide else { return nil }
            return (country == .switzerland ? "holidays.regional.canton" : "holidays.regional.state").localized
        case .observance: return "holidays.observance".localized
        case .school: return "holidays.school".localized
        }
    }

    private var locale: Locale { Locale(identifier: languageCode) }

    private func monthTitle(_ date: Date) -> String {
        date.formatted(.dateTime.month(.wide).year().locale(locale)).uppercased()
    }

    private func dayNumber(_ date: Date) -> String {
        date.formatted(.dateTime.day().locale(locale))
    }

    private func weekday(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).locale(locale))
    }

    private func longDate(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(locale))
    }
}
