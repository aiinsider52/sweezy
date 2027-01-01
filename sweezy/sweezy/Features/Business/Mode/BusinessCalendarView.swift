import SwiftUI

/// Weeks to swipe through, the day's bookings, and one button that closes a day.
struct BusinessCalendarView: View {
    @EnvironmentObject private var store: BusinessModeStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true
    @Namespace private var pill

    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var week: Int? = 0
    @State private var editor: BusinessEditor?

    private static let weekCount = 16
    private var calendar: Calendar { var value = Calendar(identifier: .gregorian); value.firstWeekday = 2; value.locale = AppLanguage.current.locale; return value }
    private var monday: Date { calendar.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date() }

    var body: some View {
        BusinessPage {
            HStack(spacing: 12) {
                BusinessTitle(text: "bm.cal.title".localized)
                Spacer(minLength: 0)
                Text(month)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(JourneyVisual.secondaryText)
                    .contentTransition(.opacity)
                    .animation(.easeOut(duration: 0.2), value: month)
                BusinessRoundButton(icon: "plus", label: "bm.cal.add".localized, isFilled: true) { editor = .booking(day: day) }
                    .accessibilityIdentifier("business.calendar.add")
            }
            .padding(.top, 14)
            .businessRise()
            weeks.padding(.horizontal, -20).padding(.top, 14).businessRise(1)
            HStack(alignment: .firstTextBaseline) {
                Text(dayTitle).font(.system(size: 22, weight: .black)).foregroundStyle(JourneyVisual.primaryText).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                if canClose {
                    Button((store.isClosed(day) ? "bm.cal.open_day" : "bm.cal.close_day").localized) {
                        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                        Task { await store.setDays([day], closed: !store.isClosed(day)) }
                    }
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(JourneyVisual.accentText)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("business.calendar.close")
                }
            }
            .padding(.top, 18)
            bookings
            BusinessRow(icon: "clock", swatch: JourneyCategoryPalette.sky, title: "bm.todo.hours".localized, value: hours) { editor = .availability }
                .padding(.top, 26)
                .businessRise(3)
        }
        .businessEditor($editor)
        .onChange(of: requestedDay, initial: true) { _, date in
            guard let date else { return }
            store.openBookingID = nil
            day = calendar.startOfDay(for: date)
            // Weeks that are over are not in the strip; the bookings of the day are shown all the same.
            week = min(max(calendar.dateComponents([.weekOfYear], from: monday, to: day).weekOfYear ?? 0, 0), Self.weekCount - 1)
        }
    }

    /// The day of the booking a push was about, as soon as the booking has been loaded.
    private var requestedDay: Date? {
        store.openBookingID.flatMap { id in store.bookings.first { $0.id == id }?.startsAt }
    }

    /// The month on screen, so a swipe through the weeks never loses its place.
    private var month: String {
        let thursday = calendar.date(byAdding: .day, value: (week ?? 0) * 7 + 3, to: monday) ?? Date()
        return BusinessText.cased(thursday.formatted(.dateTime.month(.wide).locale(AppLanguage.current.locale)))
    }

    private var canClose: Bool { store.closedDays != nil && day >= calendar.startOfDay(for: Date()) && (store.isWorking(day) || store.isClosed(day)) }

    private var dayTitle: String {
        let date = BusinessText.dayAndMonth(day)
        if calendar.isDateInToday(day) { return "bm.cal.today".localized(with: date) }
        if calendar.isDateInTomorrow(day) { return "bm.cal.tomorrow".localized(with: date) }
        return "\(BusinessText.weekday(day).prefix(1).uppercased())\(BusinessText.weekday(day).dropFirst()), \(date)"
    }

    @ViewBuilder private var bookings: some View {
        let list = store.bookings(on: day)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(list) { BusinessBookingRow(booking: $0) }
            if list.isEmpty || store.isClosed(day) {
                Text((store.isClosed(day) ? (list.isEmpty ? "bm.cal.closed" : "bm.cal.closed.kept") : store.isWorking(day) ? "bm.cal.free" : store.hasHours ? "bm.cal.off" : "bm.cal.no_hours").localized)
                    .font(.system(size: 17))
                    .foregroundStyle(JourneyVisual.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .id(day)
        .businessRise()
    }

    private var weeks: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 0) {
                ForEach(0..<Self.weekCount, id: \.self) { index in
                    HStack(spacing: 4) {
                        ForEach(0..<7, id: \.self) { offset in
                            if let date = calendar.date(byAdding: .day, value: index * 7 + offset, to: monday) { cell(date) }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 14)
                    .padding(.bottom, 4)
                    .containerRelativeFrame(.horizontal)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $week)
        .frame(height: 104)
        .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.74), value: day)
    }

    private func cell(_ date: Date) -> some View {
        let isOn = calendar.isDate(date, inSameDayAs: day), isClosed = store.isClosed(date)
        let isPast = date < calendar.startOfDay(for: Date()), hasBookings = !store.bookings(on: date).isEmpty
        return Button { day = date } label: {
            VStack(spacing: 5) {
                Text(BusinessText.shortWeekday(date)).font(.system(size: 14)).opacity(0.75)
                Text(BusinessText.dayNumber(date)).font(.system(size: 21, weight: .black))
            }
            .foregroundStyle(isOn && !isClosed ? BusinessInk.ink : isPast ? JourneyVisual.secondaryText : JourneyVisual.primaryText)
            .frame(maxWidth: .infinity)
            .frame(height: 84)
            .overlay(alignment: .bottom) {
                if hasBookings { Circle().fill(isOn && !isClosed ? BusinessInk.ink : BusinessInk.live).frame(width: 6, height: 6).padding(.bottom, 9) }
            }
            .background {
                if isClosed {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(BusinessInk.ice)
                        .overlay { if isOn { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(JourneyVisual.primaryText, lineWidth: 2) } }
                } else if isOn {
                    RoundedRectangle(cornerRadius: 18, style: .continuous).fill(JourneyVisual.lime).matchedGeometryEffect(id: "day", in: pill)
                }
            }
            .overlay(alignment: .top) {
                if isClosed && festiveDecor && FestiveSeason.isSeasonNow {
                    FestiveSnowDrift(cornerRadius: 16)
                        .fill(.white)
                        .overlay(FestiveSnowDrift(cornerRadius: 16).stroke(Color(red: 0.8, green: 0.84, blue: 0.88), lineWidth: 0.7))
                        .frame(height: 16)
                        .transition(.asymmetric(insertion: .offset(y: -30).combined(with: .opacity), removal: .opacity))
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.7), value: isClosed)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(BusinessText.weekday(date)), \(BusinessText.dayAndMonth(date))\(isClosed ? ", \("bm.holiday.day_closed".localized)" : "")")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// "пн–пт, 9–18" when the week is even, otherwise how many days are open.
    private var hours: String { BusinessText.hours(store.model.availability) }
}

extension BusinessText {
    static func hours(_ rules: [BusinessAvailabilityRule]) -> String {
        let active = rules.filter(\.isActive).sorted { $0.weekday < $1.weekday }
        guard let first = active.first, let last = active.last else { return "" }
        var symbols = Calendar(identifier: .gregorian)
        symbols.locale = AppLanguage.current.locale
        func day(_ index: Int) -> String { BusinessText.cased(symbols.shortWeekdaySymbols[(index + 1) % 7]) }
        func hour(_ time: String) -> String {
            let parts = time.split(separator: ":")
            guard parts.count >= 2, let hour = Int(parts[0]) else { return time }
            return parts[1] == "00" ? "\(hour)" : "\(hour):\(parts[1])"
        }
        let days = Array(Set(active.map(\.weekday))).sorted()
        let isRow = days.count == last.weekday - first.weekday + 1
        let when = days.count == 1 ? day(first.weekday) : isRow ? "\(day(first.weekday))–\(day(last.weekday))" : days.map(day).joined(separator: ", ")
        guard active.allSatisfy({ $0.startTime == first.startTime && $0.endTime == first.endTime }) else { return when }
        return "\(when), \(hour(first.startTime))–\(hour(first.endTime))"
    }
}
