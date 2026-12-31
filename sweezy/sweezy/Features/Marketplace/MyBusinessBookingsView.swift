import SwiftUI

/// Visits the person has booked with businesses: what is ahead, what is over, and what can still be changed.
struct MyBusinessBookingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = MyVisitsStore.shared
    @StateObject private var calendar = EventCalendarService()
    @State private var asksToCancel: BusinessBooking?
    @State private var moving: BusinessBooking?
    @State private var workingID: String?
    @State private var notedIDs: Set<String> = []
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                JourneyPageBackground()
                if store.savedAt == nil && !store.hasFailed {
                    ProgressView().tint(JourneyVisual.accentText)
                } else {
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            header
                            if store.savedAt == nil {
                                unknownState
                            } else {
                                if store.hasFailed { savedNote }
                                if store.bookings.isEmpty { emptyState }
                                list("booking.list.ahead", store.upcoming)
                                list("booking.list.past", store.past)
                            }
                        }
                        .padding(18).padding(.bottom, 32)
                    }
                    .refreshable { await store.load() }
                }
            }
            .navigationTitle("Мої записи".localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрити".localized) { dismiss() } } }
            .task { await store.load() }
            .sheet(item: $moving) { MoveVisitSheet(booking: $0) }
            .confirmationDialog(
                asksToCancel.map { "\(title(of: $0)), \(BusinessText.slot($0.startsAt))" } ?? "",
                isPresented: Binding(get: { asksToCancel != nil }, set: { if !$0 { asksToCancel = nil } }),
                titleVisibility: .visible, presenting: asksToCancel
            ) { booking in
                Button("Скасувати запис".localized, role: .destructive) { Task { await cancel(booking) } }
                Button("bm.booking.keep".localized, role: .cancel) {}
            } message: { _ in Text("booking.cancel.text".localized) }
            .alert("Не вдалося виконати дію".localized, isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK") { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bookings.screen")
    }

    // MARK: Around the list

    private var header: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Усі твої записи\nв одному місці".localized).font(.system(size: 32, weight: .black, design: .default)).foregroundStyle(JourneyVisual.primaryText)
            Text("booking.list.subtitle".localized).font(.subheadline).foregroundStyle(JourneyVisual.secondaryText)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, 8)
    }

    /// Nothing is saved and nobody answered: that is not the same as having no visits.
    private var unknownState: some View {
        MascotEmptyState(
            title: "booking.list.unknown".localized, subtitle: "bm.offline".localized,
            actionTitle: "bm.retry".localized, actionIdentifier: "bookings.retry", spot: .offline,
            action: { Task { await store.load() } }
        )
        .frame(maxWidth: .infinity)
    }

    private var savedNote: some View {
        BusinessSavedNote(date: store.savedAt, isLoading: store.isLoading) { Task { await store.load() } }
    }

    private var emptyState: some View {
        VStack(spacing: 13) {
            Image(EmptyStateSpot.noBookings.asset).resizable().scaledToFit().frame(width: 128, height: 128).accessibilityHidden(true)
            Text("Записів поки немає".localized).font(.title3.bold()).foregroundStyle(JourneyVisual.primaryText)
            Text("Відкрий послугу перевіреного бізнесу та обери вільний час.".localized).font(.subheadline).foregroundStyle(JourneyVisual.secondaryText).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 42).padding(.horizontal, 24)
        .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 24))
    }

    @ViewBuilder private func list(_ title: String, _ bookings: [BusinessBooking]) -> some View {
        if !bookings.isEmpty {
            Text(title.localized)
                .font(.title3.weight(.black))
                .foregroundStyle(JourneyVisual.primaryText)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 6)
            ForEach(bookings) { bookingCard($0) }
        }
    }

    // MARK: One visit

    private func title(of booking: BusinessBooking) -> String { booking.businessName ?? "business.booking.fallback_name".localized }

    private func bookingCard(_ booking: BusinessBooking) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title(of: booking)).font(.headline).foregroundStyle(JourneyVisual.primaryText)
                    if let service = booking.serviceTitle { Text(service).font(.caption).foregroundStyle(JourneyVisual.secondaryText) }
                    Text(booking.startsAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: AppLanguage.current.locale))).font(.subheadline.bold()).foregroundStyle(Theme.Colors.textPrimary)
                }
                Spacer()
                statusBadge(booking)
            }
            .accessibilityElement(children: .combine)
            if let location = booking.location, !location.isEmpty {
                Button { ChatCardLink.route(to: location) } label: {
                    Label(location, systemImage: "mappin.and.ellipse").font(.subheadline).foregroundStyle(JourneyVisual.accentText).multilineTextAlignment(.leading)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("business.page.route".localized)
            }
            if !booking.notes.isEmpty { Text(booking.notes).font(.caption).foregroundStyle(JourneyVisual.secondaryText).lineLimit(3) }
            if canChange(booking) { actions(booking) }
        }
        .padding(17)
        .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(JourneyVisual.softBorder))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bookings.visit.\(booking.id)")
    }

    private func actions(_ booking: BusinessBooking) -> some View {
        VStack(spacing: 8) {
            // Without the service nobody knows how long the visit takes, so there are no times to offer.
            if booking.serviceID != nil {
                action("booking.move.customer".localized, icon: "calendar.badge.clock") { moving = booking }
                    .accessibilityIdentifier("bookings.move")
            }
            if booking.status == "confirmed" {
                let isNoted = notedIDs.contains(booking.id)
                action((isNoted ? "journey.event.in_calendar" : "chat.meeting.calendar").localized, icon: isNoted ? "checkmark" : "calendar.badge.plus") { note(booking) }
                    .disabled(isNoted)
            }
            action("Скасувати запис".localized, icon: "xmark.circle", isBusy: workingID == booking.id, isRed: true) { asksToCancel = booking }
                .accessibilityIdentifier("bookings.cancel")
        }
        .disabled(workingID != nil)
    }

    private func action(_ title: String, icon: String, isBusy: Bool = false, isRed: Bool = false, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack {
                if isBusy { ProgressView().tint(JourneyVisual.primaryText) }
                Text(title)
                Spacer()
                Image(systemName: icon)
            }
            .font(.subheadline.bold()).foregroundStyle(JourneyVisual.primaryText).padding(.horizontal, 15).frame(minHeight: 46)
            .background(isRed ? Color.red.opacity(0.16) : JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    private func statusBadge(_ booking: BusinessBooking) -> some View {
        let color: Color
        switch booking.status {
        case "confirmed": color = JourneyVisual.accentText
        case "completed": color = JourneyVisual.secondaryText
        case "cancelled": color = .red
        case "no_show": color = .orange
        default: color = JourneyVisual.primaryText
        }
        return Text(booking.statusTitle.uppercased()).font(.caption2.bold()).foregroundStyle(color).padding(.horizontal, 9).padding(.vertical, 6).background(color.opacity(0.12), in: Capsule())
    }

    private func canChange(_ booking: BusinessBooking) -> Bool {
        booking.startsAt > Date() && ["requested", "confirmed"].contains(booking.status)
    }

    private func cancel(_ booking: BusinessBooking) async {
        workingID = booking.id
        defer { workingID = nil }
        do { try await store.cancel(booking) } catch { errorMessage = BusinessText.problem(error) }
    }

    private func note(_ booking: BusinessBooking) {
        Task {
            do {
                try await calendar.add(title: [title(of: booking), booking.serviceTitle].compactMap(\.self).joined(separator: ", "), startsAt: booking.startsAt, location: booking.location ?? "")
                notedIDs.insert(booking.id)
            } catch { errorMessage = error.localizedDescription }
        }
    }
}

extension BusinessBooking {
    /// The state of a visit in the words of the person who booked it.
    var statusTitle: String {
        switch status {
        case "confirmed": return "Підтверджено".localized
        case "completed": return "Завершено".localized
        case "cancelled": return "Скасовано".localized
        case "no_show": return "Не відбувся".localized
        default: return "Очікує".localized
        }
    }
}

/// "No connection, saved at 14:05", with one tap to ask again.
struct BusinessSavedNote: View {
    let date: Date?
    let isLoading: Bool
    let retry: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "wifi.slash").font(.system(size: 15, weight: .bold)).accessibilityHidden(true)
            Text(date.map { "booking.saved_at".localized(with: BusinessText.savedAt($0)) } ?? "bm.offline".localized)
                .font(.system(size: 14, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: retry) {
                Group {
                    if isLoading { ProgressView().tint(JourneyVisual.primaryText) } else { Image(systemName: "arrow.clockwise").font(.system(size: 16, weight: .bold)) }
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isLoading)
            .accessibilityLabel("bm.retry".localized)
        }
        .foregroundStyle(JourneyVisual.primaryText)
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("business.saved_note")
    }
}

// MARK: - Another time

/// The customer moves a visit. Until the server agrees, the old time stays theirs.
private struct MoveVisitSheet: View {
    let booking: BusinessBooking
    @Environment(\.dismiss) private var dismiss
    @State private var slot: BusinessBookingSlot?
    @State private var round = 0
    @State private var isMoving = false
    @State private var errorMessage: String?

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .top) {
                    BusinessTitle(text: "booking.move.customer".localized, size: 30)
                    Spacer()
                    BusinessRoundButton(icon: "xmark", label: "common.close".localized) { dismiss() }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text([booking.businessName, booking.serviceTitle].compactMap(\.self).joined(separator: ", ")).font(.headline)
                    Text("booking.move.now".localized(with: BusinessText.slot(booking.startsAt))).font(.subheadline).foregroundStyle(JourneyVisual.secondaryText)
                }
                .foregroundStyle(JourneyVisual.primaryText)
                BusinessSlotPicker(
                    businessID: booking.businessUserID, serviceID: booking.serviceID ?? "",
                    dayTitle: "booking.move.day".localized, timeTitle: "booking.move.time".localized,
                    moving: booking.startsAt, round: round, selection: $slot
                )
            }
            .padding(20)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                Text((booking.status == "confirmed" ? "booking.move.note.confirmed" : "booking.move.note").localized)
                    .font(.system(size: 13))
                    .foregroundStyle(JourneyVisual.secondaryText)
                    .multilineTextAlignment(.center)
                BusinessPrimaryButton(
                    title: slot.map { "booking.move.to".localized(with: BusinessText.slot($0.startsAt)) } ?? "booking.move.pick".localized,
                    isEnabled: slot != nil, isBusy: isMoving, action: move
                )
                .accessibilityIdentifier("bookings.move.confirm")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(JourneyVisual.pageBackground)
        }
        .background(JourneyVisual.pageBackground.ignoresSafeArea())
        .interactiveDismissDisabled(isMoving)
        .alert("booking.move.failed".localized, isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("common.ok".localized) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    private func move() {
        guard let slot else { return }
        isMoving = true
        Task {
            defer { isMoving = false }
            do {
                try await MyVisitsStore.shared.move(booking, to: slot.startsAt)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                dismiss()
            } catch {
                errorMessage = BusinessText.problem(error)
                if (error as NSError).code == 409 { self.slot = nil; round += 1 }
            }
        }
    }
}

// MARK: - Ways in

/// The calendar in the top bar of the market. A guest signs in first and lands on the list.
struct MyVisitsButton: View {
    @EnvironmentObject private var sessionManager: SessionManager
    @EnvironmentObject private var appContainer: AppContainer
    @EnvironmentObject private var lockManager: AppLockManager
    @ObservedObject private var store = MyVisitsStore.shared
    @State private var isOpen = false
    @State private var asksToSignIn = false

    var body: some View {
        Button {
            if sessionManager.isAuthenticated { isOpen = true } else { asksToSignIn = true }
        } label: {
            Image(systemName: "calendar")
                .font(.system(size: 20, weight: .semibold))
                .foregroundColor(JourneyVisual.primaryText)
                .overlay(alignment: .topTrailing) {
                    if !store.upcoming.isEmpty {
                        Circle().fill(JourneyVisual.lime).overlay(Circle().stroke(JourneyVisual.pageBackground, lineWidth: 2)).frame(width: 12, height: 12).offset(x: 5, y: -4)
                    }
                }
                .frame(width: 44, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(CardPressStyle())
        .accessibilityLabel("Мої записи".localized)
        .accessibilityValue(store.upcoming.first.map { BusinessText.slot($0.startsAt) } ?? "")
        .accessibilityIdentifier("marketplace.bookings")
        .fullScreenCover(isPresented: $isOpen) { MyBusinessBookingsView() }
        .sheet(isPresented: $asksToSignIn, onDismiss: { if sessionManager.isAuthenticated { isOpen = true } }) {
            AuthEntryView(showsCloseButton: true) { asksToSignIn = false }
                .environment(\.locale, appContainer.currentLocale)
                .environmentObject(appContainer)
                .environmentObject(lockManager)
                .environmentObject(sessionManager)
        }
        .onChange(of: sessionManager.isAuthenticated) { _, isSignedIn in if isSignedIn { asksToSignIn = false } }
    }
}

/// One row on the home page, only while a visit is ahead.
struct UpcomingVisitRow: View {
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var store = MyVisitsStore.shared
    @State private var isOpen = false

    var body: some View {
        // The empty stack keeps the question alive while there is nothing to show.
        VStack(spacing: 0) {
            if let visit = store.upcoming.first {
                Button { isOpen = true } label: {
                    EditorialRow(
                        icon: "calendar.badge.clock",
                        title: visit.businessName ?? "business.booking.fallback_name".localized,
                        subtitle: [BusinessText.slot(visit.startsAt), visit.serviceTitle, visit.status == "requested" ? "booking.waiting".localized : nil].compactMap(\.self).joined(separator: " · "),
                        showsDivider: false
                    )
                }
                .buttonStyle(CardPressStyle())
                .padding(.top, 8)
                .accessibilityHint("Мої записи".localized)
                .accessibilityIdentifier("home.visit")
            }
        }
        // Signing in happens on top of this page, which stays where it is.
        .task(id: "\(store.account ?? "") \(scenePhase)") { if scenePhase == .active { await store.refreshIfOld() } }
        .fullScreenCover(isPresented: $isOpen) { MyBusinessBookingsView() }
    }
}
