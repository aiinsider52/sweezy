import SwiftUI

struct EventDetailView: View {
    @EnvironmentObject private var appContainer: AppContainer
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    let eventId: String
    private let initialEvent: EventListing?

    @State private var event: EventListing?
    @State private var isLoading = true
    @State private var error: Error?
    @StateObject private var calendarService = EventCalendarService()
    @State private var actionMessage: String?

    init(eventId: String, initialEvent: EventListing? = nil) {
        self.eventId = eventId
        self.initialEvent = initialEvent
        _event = State(initialValue: initialEvent)
        _isLoading = State(initialValue: initialEvent == nil)
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            JourneyVisual.pageBackground.ignoresSafeArea()

            if isLoading {
                ProgressView()
                    .tint(JourneyVisual.primaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let event {
                detailContent(event)
            } else {
                errorState
            }

            closeButton
        }
        .interactiveSwipeBackEnabled()
        .task { await loadDetail() }
        .safeAreaInset(edge: .bottom) {
            if let event {
                bottomActionBar(event: event)
            }
        }
    }

    private func detailContent(_ event: EventListing) -> some View {
        // The column is pinned to the screen width, so nothing inside can make the page drag sideways.
        GeometryReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    heroSection(event, width: proxy.size.width)

                    VStack(alignment: .leading, spacing: 26) {
                        factsList(event)
                        eventActions(event)
                        descriptionSection(event)
                        organizerRow(event)
                        if let credit = event.imageCredit {
                            Text("journey.event.photo_credit".localized(with: credit))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(JourneyVisual.secondaryText.opacity(0.8))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.horizontal, Editorial.pagePadding)
                    .padding(.top, 22)
                    .padding(.bottom, 36)
                }
                .frame(width: proxy.size.width, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
    }

    // MARK: Hero

    /// The photo full width, a dark fade at the bottom, then category, "on now" and the title on it.
    private func heroSection(_ event: EventListing, width: CGFloat) -> some View {
        EventCoverImage(event: event, width: width, height: 430)
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.28), location: 0),
                        .init(color: .clear, location: 0.22),
                        .init(color: .clear, location: 0.42),
                        .init(color: .black.opacity(0.82), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 12) {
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

                    Text(event.title)
                        .font(Editorial.display(32))
                        .tracking(-0.8)
                        .foregroundColor(.white)
                        .lineLimit(3)
                        .minimumScaleFactor(0.7)
                        .fixedSize(horizontal: false, vertical: true)
                        .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
                        .accessibilityAddTraits(.isHeader)

                    if let until = event.runningUntil() {
                        HStack(spacing: 7) {
                            Circle().fill(JourneyVisual.lime).frame(width: 7, height: 7)
                            Text("journey.event.running_until".localized(with: until.formatted(.dateTime.day().month(.abbreviated).locale(locale))).uppercased())
                                .font(.system(size: 11, weight: .heavy))
                                .tracking(0.5)
                        }
                        .foregroundColor(JourneyVisual.lime)
                        .padding(.horizontal, 11)
                        .frame(height: 28)
                        .background(Color.black.opacity(0.78), in: Capsule())
                    }
                }
                .padding(.horizontal, Editorial.pagePadding)
                .padding(.bottom, 22)
            }
            .frame(width: width, height: 430)
            .clipped()
    }

    // MARK: Facts

    private func factsList(_ event: EventListing) -> some View {
        VStack(spacing: 0) {
            EventFactRow(icon: "calendar", label: "journey.event.when".localized, value: dateText(event), detail: timeText(event))
            EventFactRow(icon: "mappin.and.ellipse", label: "journey.event.location".localized, value: locationTitle(event), detail: addressLine(event)) {
                if let mapsURL = mapsURL(event) {
                    Link(destination: mapsURL) {
                        Text("journey.event.route".localized)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(JourneyVisual.primaryText)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .overlay(Capsule().strokeBorder(JourneyVisual.softBorder, lineWidth: 1))
                    }
                }
            }
            EventFactRow(icon: "ticket", label: "journey.event.entry".localized, value: priceText(event), showsDivider: false)
        }
        .padding(.horizontal, 14)
        .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(JourneyVisual.softBorder, lineWidth: 1))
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

    private func descriptionSection(_ event: EventListing) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            EditorialSectionHeader(title: "journey.event.about".localized)
            Text(event.description)
                .font(.system(size: 16, weight: .regular))
                .foregroundColor(JourneyVisual.primaryText.opacity(0.86))
                .lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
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

    // MARK: Bottom bar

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

    private var closeButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "xmark")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(.black)
                .frame(width: 40, height: 40)
                .background(.white.opacity(0.92), in: Circle())
                .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.94, hapticStyle: .light))
        .accessibilityLabel("common.close".localized)
        .padding(.top, 14)
        .padding(.trailing, 16)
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

    private func timeText(_ event: EventListing) -> String {
        guard let startsAt = event.startsAt else { return "journey.event.time_tbd".localized }
        // "On now · until …" already sits on the photo; here only where to find the hours.
        if event.isMultiDay { return "journey.event.hours_below".localized }
        let start = startsAt.formatted(.dateTime.hour().minute().locale(locale))
        if let endsAt = event.endsAt {
            return "\(start) — \(endsAt.formatted(.dateTime.hour().minute().locale(locale)))"
        }
        return start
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
        let parts = [event.address, event.city].compactMap { $0 }.filter { !$0.isEmpty }
        let line = parts.joined(separator: ", ")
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
        let anchor = event.runningUntil() ?? event.startsAt
        guard let anchor,
              let fireDate = Calendar.current.date(byAdding: .day, value: -1, to: anchor),
              fireDate > Date() else {
            actionMessage = "journey.event.date_missing".localized
            return
        }
        Task { @MainActor in
            if appContainer.notificationService.authorizationStatus == .notDetermined {
                _ = await appContainer.notificationService.requestPermission()
            }
            let success = await appContainer.notificationService.scheduleReminder(
                id: "event.\(event.id)",
                title: event.title,
                body: "journey.event.reminder_body_format".localized(with: fullLocationText(event)),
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

// MARK: - Pieces

/// The event's own photo when the server has one, otherwise the illustrated city picture.
struct EventCoverImage: View {
    let event: EventListing
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        ZStack {
            FittedAssetImage(name: EventCoverImage.fallbackName(for: event), height: height)
            if let url = event.imageURL {
                AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.25))) { phase in
                    if let image = phase.image {
                        image
                            .resizable()
                            .scaledToFill()
                            .frame(width: width, height: height)
                            .clipped()
                            .transition(.opacity)
                    }
                }
            }
        }
        .frame(width: width, height: height)
        .clipped()
        .accessibilityHidden(true)
    }

    static func fallbackName(for event: EventListing) -> String {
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

/// Icon square, small label, the value and an optional second line; hairline under it.
private struct EventFactRow<Accessory: View>: View {
    let icon: String
    let label: String
    let value: String
    var detail: String? = nil
    var showsDivider = true
    @ViewBuilder var accessory: Accessory

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .frame(width: 36, height: 36)
                    .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(label)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(JourneyVisual.secondaryText)
                    Text(value)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(JourneyVisual.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    if let detail, !detail.isEmpty {
                        Text(detail)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(JourneyVisual.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                accessory
            }
            .padding(.vertical, 13)
            if showsDivider {
                Rectangle().fill(JourneyVisual.hairline).frame(height: 1).padding(.leading, 48)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

extension EventFactRow where Accessory == EmptyView {
    init(icon: String, label: String, value: String, detail: String? = nil, showsDivider: Bool = true) {
        self.init(icon: icon, label: label, value: value, detail: detail, showsDivider: showsDivider) { EmptyView() }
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
