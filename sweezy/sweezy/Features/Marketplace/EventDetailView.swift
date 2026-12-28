import SwiftUI
import MapKit

struct EventDetailView: View {
    @EnvironmentObject private var appContainer: AppContainer
    @EnvironmentObject private var lockManager: AppLockManager
    @EnvironmentObject private var sessionManager: SessionManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let eventId: String
    private let initialEvent: EventListing?

    @State private var event: EventListing?
    @State private var isLoading = true
    @State private var error: Error?
    @StateObject private var calendarService = EventCalendarService()
    @State private var actionMessage: String?
    /// Read only by the cover photo and the top bar, never here: see `ScrollTracker`.
    @State private var scroll = ScrollTracker(coverHeight: Self.heroHeight)
    @State private var runMeterFilled = false
    @State private var showAuth = false
    @State private var showReportReasons = false
    @State private var isReporting = false
    @State private var showReportAnswer = false
    @State private var reportAnswer = (title: "", text: "")

    private static let heroHeight: CGFloat = 470
    private static let ticketInk = JourneyVisual.black

    init(eventId: String, initialEvent: EventListing? = nil) {
        self.eventId = eventId
        self.initialEvent = initialEvent
        _event = State(initialValue: initialEvent)
        _isLoading = State(initialValue: initialEvent == nil)
    }

    var body: some View {
        ZStack(alignment: .top) {
            JourneyPageBackground()

            if isLoading {
                ProgressView()
                    .tint(JourneyVisual.primaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let event {
                detailContent(event)
            } else {
                errorState
            }

            CollapsingBar(tracker: scroll) { topBar(collapsed: event != nil && $0) }
        }
        .interactiveSwipeBackEnabled()
        .task { await loadDetail() }
        .safeAreaInset(edge: .bottom) {
            if let event {
                bottomActionBar(event: event)
            }
        }
        // The reasons wait until the sign-in sheet is gone: two of these cannot be shown at once.
        .sheet(isPresented: $showAuth, onDismiss: { if sessionManager.isAuthenticated { showReportReasons = true } }) {
            AuthEntryView(showsCloseButton: true) { showAuth = false }
                .environment(\.locale, appContainer.currentLocale)
                .environmentObject(appContainer)
                .environmentObject(lockManager)
                .environmentObject(sessionManager)
        }
        .confirmationDialog("journey.event.report.title".localized, isPresented: $showReportReasons, titleVisibility: .visible) {
            ForEach(EventReportReason.allCases) { reason in
                Button(reason.title) { submitReport(reason) }
            }
            Button("common.cancel".localized, role: .cancel) {}
        }
        .alert(reportAnswer.title, isPresented: $showReportAnswer) {
            Button("common.ok".localized, role: .cancel) {}
        } message: {
            Text(reportAnswer.text)
        }
    }

    private func detailContent(_ event: EventListing) -> some View {
        let parts = EventDescriptionParts(description: event.description)
        // The column is pinned to the screen width, so nothing inside can make the page drag sideways.
        return GeometryReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    heroSection(event, parts: parts, width: proxy.size.width)

                    VStack(alignment: .leading, spacing: 30) {
                        ticket(event, parts: parts)
                        eventActions(event)
                        aboutSection(parts)
                        if !parts.hours.isEmpty {
                            hoursSection(parts)
                        }
                        locationSection(event)
                        organizerRow(event)
                        if let credit = event.imageCredit {
                            Text("journey.event.photo_credit".localized(with: credit))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(JourneyVisual.secondaryText.opacity(0.8))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        // Only its author sees an event before it is approved.
                        if event.status == .approved, event.authorID == nil || event.authorID != sessionManager.currentUser?.id { reportButton }
                    }
                    .padding(.horizontal, Editorial.pagePadding)
                    .padding(.top, 20)
                    .padding(.bottom, 36)
                }
                .frame(width: proxy.size.width, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, offset in
                scroll.update(offset: offset, collapsesAt: Self.heroHeight - 110)
            }
        }
    }

    // MARK: Hero

    /// Full-bleed photo that drifts slower than the page and stretches when pulled down,
    /// with the category, the title and a live "open now" line on it.
    private func heroSection(_ event: EventListing, parts: EventDescriptionParts, width: CGFloat) -> some View {
        ZStack(alignment: .bottomLeading) {
            EventDetailCover(event: event, width: width, height: Self.heroHeight, scroll: scroll)

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Text(event.category.displayName.uppercased())
                        .font(.system(size: 11, weight: .heavy))
                        .tracking(0.6)
                        .foregroundColor(.black)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(JourneyVisual.lime, in: Capsule())
                    if !event.city.isEmpty {
                        Label(event.city, systemImage: "mappin")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .background(.black.opacity(0.35), in: Capsule())
                            .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 1))
                    }
                }

                Text(event.title.uppercased(with: locale))
                    .font(Editorial.display(38))
                    .tracking(-1)
                    .foregroundColor(.white)
                    .lineLimit(4)
                    .minimumScaleFactor(0.6)
                    .fixedSize(horizontal: false, vertical: true)
                    .shadow(color: .black.opacity(0.25), radius: 10, y: 2)
                    .accessibilityAddTraits(.isHeader)

                if let status = heroStatus(event, parts: parts) {
                    EventStatusPill(text: status.text, isLive: status.isLive)
                }
            }
            .padding(.horizontal, Editorial.pagePadding)
            .padding(.bottom, 24)
        }
        .frame(width: width, height: Self.heroHeight, alignment: .bottomLeading)
    }

    /// "Відкрито · до 22:00" while a market runs, "Через 8 днів" before, "Завершилась" after.
    private func heroStatus(_ event: EventListing, parts: EventDescriptionParts, now: Date = Date()) -> (text: String, isLive: Bool)? {
        if let end = event.endsAt ?? event.startsAt, end < now {
            return ("journey.event.ended".localized, false)
        }
        if event.runningUntil(now: now) != nil {
            switch parts.todayStatus(now: now) {
            case .openUntil(let time): return ("journey.event.open_until".localized(with: time.text), true)
            case .opensAt(let time): return ("journey.event.opens_at".localized(with: time.text), false)
            case .closedNow: return ("journey.event.closed_now".localized, false)
            case .closedToday: return ("journey.event.closed_today".localized, false)
            case nil:
                let until = event.runningUntil(now: now) ?? now
                return ("journey.event.running_until".localized(with: until.formatted(.dateTime.day().month(.abbreviated).locale(locale))), true)
            }
        }
        guard let start = event.startsAt else { return nil }
        if start <= now { return ("journey.event.on_now".localized, true) }
        let days = EventListing.daysFromToday(to: start, now: now)
        let time = start.formatted(.dateTime.hour().minute().locale(locale))
        switch days {
        case 0: return ("journey.event.today_at".localized(with: time), false)
        case 1: return ("journey.event.tomorrow_at".localized(with: time), false)
        default: return ("journey.event.starts_in".localized(with: "\(days) \(FestiveSeason.daysWord(days))"), false)
        }
    }

    // MARK: Ticket

    /// The when, the entry and today's hours as a ticket: an ink stub with a perforated tear line.
    private func ticket(_ event: EventListing, parts: EventDescriptionParts) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                Text("journey.event.when".localized.uppercased(with: locale))
                    .font(.system(size: 10, weight: .heavy))
                    .tracking(1)
                    .foregroundColor(.white.opacity(0.5))
                ticketDates(event)
                runMeter(event)
            }
            .padding(.horizontal, 22)
            .padding(.top, 20)
            .padding(.bottom, 22)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(TicketPart(edge: .top).fill(Self.ticketInk))
            .overlay(alignment: .bottom) {
                Line()
                    .stroke(.white.opacity(0.28), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [2, 6]))
                    .frame(height: 1)
                    .padding(.horizontal, 20)
            }

            HStack(alignment: .top, spacing: 0) {
                stubCell(label: "journey.event.entry".localized, value: priceText(event), highlight: event.isFree)
                Rectangle().fill(.white.opacity(0.14)).frame(width: 1)
                if let today = parts.hours.first(where: \.isToday), event.runningUntil() != nil, !today.value.isEmpty {
                    stubCell(label: "journey.event.today_badge".localized, value: today.value)
                        .padding(.leading, 18)
                } else {
                    stubCell(label: "journey.event.location".localized, value: locationTitle(event))
                        .padding(.leading, 18)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 22)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(TicketPart(edge: .bottom).fill(Self.ticketInk))
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func ticketDates(_ event: EventListing) -> some View {
        if let start = event.startsAt {
            if event.isMultiDay, let end = event.endsAt {
                let showsYear = Calendar.current.component(.year, from: start) != Calendar.current.component(.year, from: end)
                HStack(alignment: .center, spacing: 14) {
                    ticketDay(start, caption: monthCaption(start, year: showsYear))
                    Image(systemName: "arrow.right")
                        .font(.system(size: 22, weight: .heavy))
                        .foregroundColor(JourneyVisual.lime)
                        .accessibilityHidden(true)
                    ticketDay(end, caption: monthCaption(end, year: showsYear))
                    Spacer(minLength: 0)
                }
            } else {
                HStack(alignment: .center, spacing: 14) {
                    ticketDay(start, caption: [
                        start.formatted(.dateTime.weekday(.abbreviated).locale(locale)),
                        monthCaption(start, year: false)
                    ].joined(separator: " · "))
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(start.formatted(.dateTime.hour().minute().locale(locale)))
                            .font(Editorial.display(44))
                            .tracking(-1.5)
                            .monospacedDigit()
                            .foregroundColor(JourneyVisual.lime)
                        if let end = event.endsAt, end > start {
                            Text("— \(end.formatted(.dateTime.hour().minute().locale(locale)))")
                                .font(.system(size: 13, weight: .bold).monospacedDigit())
                                .foregroundColor(.white.opacity(0.55))
                        }
                    }
                }
            }
        } else {
            Text("journey.event.date_tbd".localized)
                .font(.system(size: 20, weight: .heavy))
                .foregroundColor(.white)
        }
    }

    private func ticketDay(_ date: Date, caption: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(date.formatted(.dateTime.day(.twoDigits).locale(locale)))
                .font(Editorial.display(60))
                .tracking(-2.5)
                .monospacedDigit()
                .foregroundColor(.white)
            Text(caption.uppercased(with: locale))
                .font(.system(size: 11, weight: .heavy))
                .tracking(0.8)
                .foregroundColor(.white.opacity(0.55))
                .lineLimit(1)
        }
    }

    private func monthCaption(_ date: Date, year: Bool) -> String {
        year
            ? date.formatted(.dateTime.month(.abbreviated).year().locale(locale))
            : date.formatted(.dateTime.month(.abbreviated).locale(locale))
    }

    /// "День 33 з 35 · Ще 2 дні" over a lime bar that fills to how far the run has got.
    @ViewBuilder
    private func runMeter(_ event: EventListing) -> some View {
        if let day = event.runDay(), let length = event.runLength(), length > 1, let end = event.endsAt {
            let left = EventListing.daysFromToday(to: end)
            let fraction = min(1, max(0.04, Double(day) / Double(length)))
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("journey.event.day_of".localized(with: "\(day)", "\(length)"))
                        .foregroundColor(.white.opacity(0.6))
                    Spacer(minLength: 8)
                    Text(left <= 0 ? "journey.event.last_day".localized : "journey.event.days_left".localized(with: "\(left) \(FestiveSeason.daysWord(left))"))
                        .foregroundColor(JourneyVisual.lime)
                }
                .font(.system(size: 12, weight: .heavy).monospacedDigit())

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.12))
                        Capsule()
                            .fill(JourneyVisual.lime)
                            .frame(width: proxy.size.width * (runMeterFilled ? fraction : 0))
                    }
                }
                .frame(height: 6)
            }
            .onAppear {
                guard !runMeterFilled else { return }
                if reduceMotion {
                    runMeterFilled = true
                } else {
                    withAnimation(.spring(response: 0.9, dampingFraction: 0.85).delay(0.25)) { runMeterFilled = true }
                }
            }
        }
    }

    private func stubCell(label: String, value: String, highlight: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label.uppercased(with: locale))
                .font(.system(size: 10, weight: .heavy))
                .tracking(1)
                .foregroundColor(.white.opacity(0.5))
            Text(value)
                .font(.system(size: 16, weight: .bold).monospacedDigit())
                .foregroundColor(highlight ? JourneyVisual.lime : .white)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Actions

    private func eventActions(_ event: EventListing) -> some View {
        let saved = appContainer.savedItems.isEventSaved(event.id)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                EventActionPill(title: saved ? "journey.event.saved".localized : "common.save".localized, icon: saved ? "heart.fill" : "heart", isOn: saved) {
                    appContainer.savedItems.toggleEvent(event.id)
                    actionMessage = appContainer.savedItems.isEventSaved(event.id) ? "journey.event.saved_message".localized : "journey.event.removed_message".localized
                }
                EventActionPill(title: "journey.event.calendar_short".localized, icon: "calendar.badge.plus") {
                    Task { @MainActor in
                        do {
                            try await calendarService.add(event)
                            actionMessage = "journey.event.added_to_calendar".localized
                        } catch {
                            actionMessage = error.localizedDescription
                        }
                    }
                }
                EventActionPill(title: "journey.event.remind_me".localized, icon: "bell") {
                    scheduleEventReminder(event)
                }
            }
            if let actionMessage {
                Label(actionMessage, systemImage: "checkmark.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: actionMessage)
    }

    // MARK: About

    @ViewBuilder
    private func aboutSection(_ parts: EventDescriptionParts) -> some View {
        if !parts.lead.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                EditorialSectionHeader(title: "journey.event.about".localized)
                Text(parts.lead)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundColor(JourneyVisual.primaryText)
                    .lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                if parts.hours.isEmpty, let note = parts.note {
                    noteText(note)
                }
            }
        }
    }

    /// The "Години" line of the description as a table, today's row marked.
    private func hoursSection(_ parts: EventDescriptionParts) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            EditorialSectionHeader(title: "journey.event.hours".localized)
            VStack(spacing: 0) {
                ForEach(parts.hours) { row in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(row.label.isEmpty ? row.value : row.label)
                            .font(.system(size: 15, weight: row.isToday ? .heavy : .semibold))
                            .foregroundColor(JourneyVisual.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        if row.isToday {
                            Text("journey.event.today_badge".localized.uppercased(with: locale))
                                .font(.system(size: 9, weight: .black))
                                .tracking(0.6)
                                .foregroundColor(.black)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 4)
                                .background(JourneyVisual.lime, in: Capsule())
                        }
                        Spacer(minLength: 12)
                        if !row.label.isEmpty {
                            Text(row.value)
                                .font(.system(size: 15, weight: row.isToday ? .heavy : .medium).monospacedDigit())
                                .foregroundColor(row.isClosed ? JourneyVisual.secondaryText : JourneyVisual.primaryText)
                                .multilineTextAlignment(.trailing)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 13)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(JourneyVisual.hairline).frame(height: 1)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if let note = parts.note {
                noteText(note)
                    .padding(.top, 6)
            }
        }
    }

    private func noteText(_ note: String) -> some View {
        Label {
            Text(note)
        } icon: {
            Image(systemName: "info.circle")
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundColor(JourneyVisual.secondaryText)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Location

    private func locationSection(_ event: EventListing) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            EditorialSectionHeader(title: "journey.event.getting_there".localized)

            EventLocationMap(queries: mapQueries(event), title: locationTitle(event)) {
                if let mapsURL = mapsURL(event) { UIApplication.shared.open(mapsURL) }
            }

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(locationTitle(event))
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(JourneyVisual.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    if let address = addressLine(event) {
                        Text(address)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(JourneyVisual.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                if let mapsURL = mapsURL(event) {
                    Link(destination: mapsURL) {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.triangle.turn.up.right.diamond.fill")
                                .foregroundColor(JourneyVisual.lime)
                            Text("journey.event.route".localized)
                                .foregroundColor(.white)
                        }
                        .font(.system(size: 14, weight: .bold))
                        .padding(.horizontal, 14)
                        .frame(height: 40)
                        .background(JourneyVisual.black, in: Capsule())
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// Address first; otherwise the Latin part of the venue ("Kleine Schanze", "Place des Lumières") with the city.
    private func mapQueries(_ event: EventListing) -> [String] {
        let country = Locale(identifier: "en").localizedString(forRegionCode: event.countryCode) ?? ""
        var queries: [String] = []
        if let address = event.address, !address.isEmpty {
            queries.append([address, country].filter { !$0.isEmpty }.joined(separator: ", "))
        }
        let latinVenueParts = (event.venueName ?? "")
            .components(separatedBy: CharacterSet(charactersIn: ",/()"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0.range(of: "\\p{Cyrillic}", options: .regularExpression) == nil }
        if let venue = latinVenueParts.first {
            queries.append([venue, event.city, country].filter { !$0.isEmpty }.joined(separator: ", "))
        }
        return queries
    }

    @ViewBuilder
    private func organizerRow(_ event: EventListing) -> some View {
        // Curated markets are listed by Sweezy, not organised by it.
        if event.organizerName.trimmingCharacters(in: .whitespaces).lowercased() != "sweezy" {
            HStack(spacing: 12) {
                Text(String(event.organizerName.prefix(1)).uppercased())
                    .font(.system(size: 17, weight: .black))
                    .foregroundColor(JourneyVisual.pageBackground)
                    .frame(width: 42, height: 42)
                    .background(JourneyVisual.primaryText, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    EditorialKicker(text: "journey.event.organizer".localized, color: JourneyVisual.secondaryText)
                    Text(event.organizerName)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(JourneyVisual.primaryText)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                if event.isVerified {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 20))
                        .foregroundColor(JourneyVisual.primaryText)
                        .accessibilityLabel("journey.marketplace.organizer_verified".localized)
                }
            }
            .padding(.vertical, 14)
            .overlay(alignment: .top) { Rectangle().fill(JourneyVisual.hairline).frame(height: 1) }
            .overlay(alignment: .bottom) { Rectangle().fill(JourneyVisual.hairline).frame(height: 1) }
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: Report

    private var reportButton: some View {
        Button {
            guard sessionManager.isAuthenticated else { showAuth = true; return }
            showReportReasons = true
        } label: {
            Label("Поскаржитися".localized, systemImage: "flag")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(JourneyVisual.secondaryText)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isReporting)
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("event.report")
    }

    private func submitReport(_ reason: EventReportReason) {
        isReporting = true
        Task {
            do {
                try await APIClient.reportEvent(id: eventId, reason: reason)
                reportAnswer = ("journey.event.report.sent.title".localized, "journey.event.report.sent.text".localized)
            } catch {
                reportAnswer = ("marketplace.error_title".localized, APIClient.eventReportFailure(error))
            }
            isReporting = false
            showReportAnswer = true
        }
    }

    // MARK: Bars

    /// The close button over the photo; once the photo has scrolled away a paper bar with the title fades in.
    private func topBar(collapsed: Bool) -> some View {
        HStack(spacing: 12) {
            Text(event?.title ?? "")
                .font(.system(size: 15, weight: .heavy))
                .foregroundColor(JourneyVisual.primaryText)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(collapsed ? 1 : 0)
                .accessibilityHidden(true)

            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.black)
                    .frame(width: 40, height: 40)
                    .background(.white.opacity(0.92), in: Circle())
                    .overlay(Circle().strokeBorder(JourneyVisual.hairline, lineWidth: collapsed ? 1 : 0))
                    .shadow(color: .black.opacity(collapsed ? 0 : 0.18), radius: 8, y: 2)
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.94, hapticStyle: .light))
            .accessibilityLabel("common.close".localized)
        }
        .padding(.leading, Editorial.pagePadding)
        .padding(.trailing, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .background {
            JourneyVisual.pageBackground
                .overlay(alignment: .bottom) { Rectangle().fill(JourneyVisual.hairline).frame(height: 1) }
                .ignoresSafeArea(edges: .top)
                .opacity(collapsed ? 1 : 0)
        }
        .animation(.easeOut(duration: 0.2), value: collapsed)
    }

    private func bottomActionBar(event: EventListing) -> some View {
        HStack(spacing: 10) {
            if let contactValue = event.contactValue, !contactValue.isEmpty {
                AuthPrimaryButton(
                    title: event.contactType == .website ? "journey.event.website".localized : "journey.event.register".localized,
                    identifier: "event.primary"
                ) {
                    openContact(type: event.contactType, value: contactValue)
                }
            }

            ShareLink(item: shareText(event)) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .frame(width: 56, height: 56)
                    .overlay(Circle().strokeBorder(JourneyVisual.softBorder, lineWidth: 1))
                    .contentShape(Circle())
            }
            .accessibilityLabel("common.share".localized)
        }
        .padding(.horizontal, Editorial.pagePadding)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background(
            JourneyVisual.pageBackground
                .overlay(alignment: .top) { Rectangle().fill(JourneyVisual.hairline).frame(height: 1) }
                .ignoresSafeArea()
        )
    }

    private var errorState: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundColor(Theme.Colors.textPrimary)
            Text("events.detail_error".localized)
                .foregroundColor(JourneyVisual.secondaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func dateText(_ event: EventListing) -> String {
        if event.isMultiDay, let start = event.startsAt, let end = event.endsAt {
            let style = Date.FormatStyle.dateTime.day().month(.wide).locale(locale)
            return "\(start.formatted(style)) – \(end.formatted(style))"
        }
        return event.startsAt?.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(locale)) ?? "journey.event.date_tbd".localized
    }

    private func fullLocationText(_ event: EventListing) -> String {
        let values = [event.venueName, event.city, event.canton]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        return values.isEmpty ? "journey.event.location_tbd".localized : values.joined(separator: ", ")
    }

    private func locationTitle(_ event: EventListing) -> String {
        if let venueName = event.venueName, !venueName.isEmpty {
            return venueName
        }
        return event.city.isEmpty ? event.canton : event.city
    }

    private func priceText(_ event: EventListing) -> String {
        event.isFree ? "journey.marketplace.free".localized : (event.priceInfo ?? "journey.event.ticket".localized)
    }

    private func addressLine(_ event: EventListing) -> String? {
        let address = event.address ?? ""
        // "Sechseläutenplatz, 8001 Zürich" already names the city.
        let city = address.localizedCaseInsensitiveContains(event.city) ? "" : event.city
        let line = [address, city].filter { !$0.isEmpty }.joined(separator: ", ")
        return line.isEmpty || line == locationTitle(event) ? nil : line
    }

    private func mapsURL(_ event: EventListing) -> URL? {
        let query = [event.venueName, event.address, event.city].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        guard !query.isEmpty,
              let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return nil }
        return URL(string: "https://maps.apple.com/?q=\(encoded)")
    }

    private func shareText(_ event: EventListing) -> String {
        var lines = [event.title, dateText(event), fullLocationText(event)]
        if event.contactType == .website, let link = event.contactValue { lines.append(link) }
        return lines.joined(separator: "\n")
    }

    private func loadDetail() async {
        if let initialEvent {
            event = initialEvent
            isLoading = false
            guard initialEvent.status == .approved else { return }
            do {
                event = try await APIClient.fetchEventDetail(id: eventId)
            } catch {
                self.error = error
            }
            return
        }
        isLoading = true
        do {
            event = try await APIClient.fetchEventDetail(id: eventId)
        } catch {
            self.error = error
        }
        isLoading = false
    }

    private func openContact(type: ContactType, value: String) {
        let urlString: String
        switch type {
        case .telegram:
            let username = value.hasPrefix("@") ? String(value.dropFirst()) : value
            urlString = "tg://resolve?domain=\(username)"
        case .whatsapp:
            let cleaned = value.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "+", with: "")
            urlString = "https://wa.me/\(cleaned)"
        case .email:
            urlString = "mailto:\(value)"
        case .phone:
            let cleaned = value.replacingOccurrences(of: " ", with: "")
            urlString = "tel:\(cleaned)"
        case .website:
            guard value.lowercased().hasPrefix("https://") else { return }
            urlString = value
        }

        guard let url = URL(string: urlString) else { return }
        UIApplication.shared.open(url) { success in
            if !success, type == .telegram,
               let webURL = URL(string: "https://t.me/\(value.hasPrefix("@") ? String(value.dropFirst()) : value)") {
                UIApplication.shared.open(webURL)
            }
        }
    }

    private func scheduleEventReminder(_ event: EventListing) {
        // A market that is already on: remind the day before it closes.
        guard let anchor = event.runningUntil() ?? event.startsAt else {
            actionMessage = "journey.event.date_missing".localized
            return
        }
        let body = event.runningUntil() == nil ? "journey.event.reminder_body_format" : "journey.event.reminder_last_day_format"
        guard let fireDate = EventReminder.date(for: anchor) else {
            actionMessage = "journey.event.reminder_too_late".localized
            return
        }
        Task { @MainActor in
            if appContainer.notificationService.authorizationStatus == .notDetermined {
                _ = await appContainer.notificationService.requestPermission()
            }
            let success = await appContainer.notificationService.scheduleReminder(
                id: "event.\(event.id)",
                title: event.title,
                body: body.localized(with: fullLocationText(event)),
                at: fireDate
            )
            if success {
                if !appContainer.savedItems.isEventSaved(event.id) { appContainer.savedItems.toggleEvent(event.id) }
                actionMessage = "moments.reminder.scheduled".localized
            } else {
                actionMessage = "journey.event.reminder_failed".localized
            }
        }
    }
}

/// The reminder says "tomorrow", so quiet hours may move it only within the day before.
enum EventReminder {
    /// The same hour the day before: a late one comes at 20:00 that evening, an early one at 9:00. Nothing once that is over.
    static func date(for moment: Date, now: Date = Date(), calendar: Calendar = .current) -> Date? {
        guard let dayBefore = calendar.date(byAdding: .day, value: -1, to: moment) else { return nil }
        let isLate = calendar.component(.hour, from: dayBefore) >= QuietHours.start
        let date = isLate
            ? calendar.date(bySettingHour: QuietHours.start - 1, minute: 0, second: 0, of: dayBefore) ?? dayBefore
            : QuietHours.awake(dayBefore, calendar: calendar)
        return date > now ? date : nil
    }
}

// MARK: - Pieces

/// The cover photo behind the title. A view of its own, so a scroll moves the photo without rebuilding the page.
private struct EventDetailCover: View {
    let event: EventListing
    let width: CGFloat
    let height: CGFloat
    let scroll: ScrollTracker

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let pull = scroll.pull
        EventCoverImage(event: event, width: width, height: height + pull)
            .offset(y: reduceMotion ? 0 : scroll.travelled * 0.4)
            .frame(width: width, height: height + pull, alignment: .top)
            .clipped()
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.32), location: 0),
                        .init(color: .clear, location: 0.2),
                        .init(color: .clear, location: 0.38),
                        .init(color: .black.opacity(0.55), location: 0.66),
                        .init(color: .black.opacity(0.9), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .offset(y: -pull)
    }
}

/// The painted scene on an event ticket. The faces are in the upper part, so a wide ticket cuts the picture from below.
struct EventScene: View {
    let name: String

    var body: some View {
        Color.clear
            .overlay(alignment: .top) { BundledPicture(name: name, size: .card) }
            .clipped()
    }
}

/// The event's own photo when the server has one, otherwise the illustrated city picture.
/// The picture only stands in when there is no photo or it failed, never while the photo loads.
struct EventCoverImage: View {
    let event: EventListing
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        CachedAsyncImage(url: event.imageURL, size: height > 300 ? .cover : .card, showsPlaceholderWhileLoading: false) {
            FittedAssetImage(name: EventCoverImage.fallbackName(for: event), height: height, alignment: .top)
        }
        .frame(width: width, height: height)
        .clipped()
        .accessibilityHidden(true)
    }

    static func fallbackName(for event: EventListing) -> String {
        pictureName(for: event.category, countryCode: event.countryCode)
    }

    /// The painted scene for a kind of event, in winter clothes during the season when there is such a version.
    static func pictureName(for category: EventCategory, countryCode: String = APIClient.countryCode) -> String {
        let name = switch category {
        case .community: "story-events"
        case .kids: "city-scene-people-" + (["AT", "DE"].contains(countryCode) ? countryCode.lowercased() : "ch")
        case .education: "journey-place-education"
        case .career: "scene-jobfair"
        case .legal: "scene-lawyer"
        case .health: "scene-healthday"
        case .language: "scene-langcafe"
        case .culture: "business-cover-events"
        case .sports: "scene-run"
        case .other: "story-find-people"
        }
        return SeasonalImage.assetName(name, festiveDecor: FestiveSeason.isActiveNow)
    }
}

/// Outlined capsule action; filled ink when it is on (saved).
private struct EventActionPill: View {
    let title: String
    let icon: String
    var isOn = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(isOn ? JourneyVisual.lime : JourneyVisual.primaryText)
                Text(title)
                    .font(.system(size: 13, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundColor(isOn ? JourneyVisual.pageBackground : JourneyVisual.primaryText)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(isOn ? JourneyVisual.primaryText : Color.clear, in: Capsule())
            .overlay(Capsule().strokeBorder(isOn ? Color.clear : JourneyVisual.softBorder, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.96, hapticStyle: .light))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Lime capsule text on a dark chip; a pulsing dot when the event is on right now.
private struct EventStatusPill: View {
    let text: String
    let isLive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulsing = false

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                if isLive {
                    Circle()
                        .fill(JourneyVisual.lime.opacity(0.5))
                        .frame(width: 16, height: 16)
                        .scaleEffect(pulsing ? 1 : 0.45)
                        .opacity(pulsing ? 0 : 1)
                }
                Circle().fill(JourneyVisual.lime).frame(width: 7, height: 7)
            }
            .frame(width: 16, height: 16)
            .accessibilityHidden(true)
            Text(text.uppercased())
                .font(.system(size: 11, weight: .heavy).monospacedDigit())
                .tracking(0.6)
                .lineLimit(1)
        }
        .foregroundColor(JourneyVisual.lime)
        .padding(.leading, 7)
        .padding(.trailing, 12)
        .frame(height: 30)
        .background(Color.black.opacity(0.78), in: Capsule())
        .onAppear {
            guard isLive, !reduceMotion else { return }
            withAnimation(.easeOut(duration: 1.5).repeatForever(autoreverses: false)) { pulsing = true }
        }
    }
}

/// One half of the ticket: rounded on the outer side, with half-circle bites where it tears off.
struct TicketPart: Shape {
    enum Edge { case top, bottom }
    let edge: Edge
    var radius: CGFloat = 26
    var bite: CGFloat = 12

    func path(in rect: CGRect) -> Path {
        let corners: RectangleCornerRadii = edge == .top
            ? .init(topLeading: radius, bottomLeading: 0, bottomTrailing: 0, topTrailing: radius)
            : .init(topLeading: 0, bottomLeading: radius, bottomTrailing: radius, topTrailing: 0)
        let body = UnevenRoundedRectangle(cornerRadii: corners, style: .continuous).path(in: rect)
        let y = edge == .top ? rect.maxY : rect.minY
        var bites = Path()
        bites.addEllipse(in: CGRect(x: rect.minX - bite, y: y - bite, width: bite * 2, height: bite * 2))
        bites.addEllipse(in: CGRect(x: rect.maxX - bite, y: y - bite, width: bite * 2, height: bite * 2))
        return body.subtracting(bites)
    }
}

private struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}

/// A still map around the venue with a lime pin; finds the place with Apple Maps search and
/// hides itself when nothing is found. Tapping it opens the route.
private struct EventLocationMap: View {
    let queries: [String]
    let title: String
    let open: () -> Void

    @State private var coordinate: CLLocationCoordinate2D?
    @State private var notFound = false

    var body: some View {
        if !notFound && !queries.isEmpty {
            ZStack {
                if let coordinate {
                    Map(
                        initialPosition: .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 650, longitudinalMeters: 650)),
                        interactionModes: []
                    ) {
                        Annotation(title, coordinate: coordinate, anchor: .center) {
                            EventMapPin()
                        }
                        .annotationTitles(.hidden)
                    }
                    .mapStyle(.standard(pointsOfInterest: .excludingAll))
                    .transition(.opacity)
                } else {
                    ImageLoadingTone()
                }
            }
            .frame(height: 200)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(JourneyVisual.hairline, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .onTapGesture(perform: open)
            .task(id: queries) { await locate() }
            .accessibilityHidden(true)
        }
    }

    private func locate() async {
        guard coordinate == nil else { return }
        for query in queries {
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = query
            guard let response = try? await MKLocalSearch(request: request).start(),
                  let item = response.mapItems.first else { continue }
            withAnimation(.easeOut(duration: 0.3)) { coordinate = item.location.coordinate }
            return
        }
        withAnimation(.easeOut(duration: 0.2)) { notFound = true }
    }
}

private struct EventMapPin: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulsing = false

    var body: some View {
        ZStack {
            Circle()
                .fill(JourneyVisual.lime.opacity(0.45))
                .frame(width: 56, height: 56)
                .scaleEffect(pulsing ? 1 : 0.3)
                .opacity(pulsing ? 0 : 1)
            Circle()
                .fill(JourneyVisual.lime)
                .frame(width: 24, height: 24)
                .overlay(Circle().strokeBorder(JourneyVisual.black, lineWidth: 4))
                .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 1.8).repeatForever(autoreverses: false)) { pulsing = true }
        }
    }
}
