import SwiftUI

/// Another time for a booking: the nearest free ones, or any time the owner names.
struct BusinessMoveSheet: View {
    let booking: BusinessBooking
    @EnvironmentObject private var store: BusinessModeStore
    @Environment(\.dismiss) private var dismiss

    /// Nothing until the server has answered.
    @State private var slots: [BusinessBookingSlot]?
    @State private var hasFailed = false
    @State private var chosen: Date?
    @State private var other: Date
    @State private var isMoving = false
    @State private var problem: String?

    init(booking: BusinessBooking) {
        self.booking = booking
        _other = State(initialValue: max(booking.startsAt, Date()))
    }

    private var length: TimeInterval { booking.endsAt.timeIntervalSince(booking.startsAt) }

    /// Who is already there at the chosen time. The booking itself is not in its own way.
    static func clash(at start: Date, moving booking: BusinessBooking, among bookings: [BusinessBooking]) -> BusinessBooking? {
        let end = start.addingTimeInterval(booking.endsAt.timeIntervalSince(booking.startsAt))
        return bookings.first { $0.id != booking.id && ["requested", "confirmed"].contains($0.status) && start < $0.endsAt && end > $0.startsAt }
    }

    private var clash: BusinessBooking? { chosen.flatMap { Self.clash(at: $0, moving: booking, among: store.bookings) } }
    private var isReady: Bool { chosen != nil && chosen != booking.startsAt && clash == nil }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    BusinessTitle(text: "bm.booking.move".localized, size: 30)
                    Spacer()
                    BusinessRoundButton(icon: "xmark", label: "common.close".localized) { dismiss() }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(booking.customerName).font(.system(size: 18, weight: .heavy)).foregroundStyle(JourneyVisual.primaryText)
                    Text("booking.move.now".localized(with: BusinessText.slot(booking.startsAt))).font(.system(size: 15)).foregroundStyle(JourneyVisual.secondaryText)
                }
                .accessibilityElement(children: .combine)
                free
                anyTime
            }
            .padding(20)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                Text((hasAccount ? "bm.move.note" : "bm.move.note.alone").localized)
                    .font(.system(size: 13))
                    .foregroundStyle(JourneyVisual.secondaryText)
                    .multilineTextAlignment(.center)
                BusinessPrimaryButton(
                    title: chosen.map { "booking.move.to".localized(with: BusinessText.slot($0)) } ?? "booking.move.pick".localized,
                    icon: "calendar", isEnabled: isReady, isBusy: isMoving, action: move
                )
                .accessibilityIdentifier("business.move.confirm")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(JourneyVisual.pageBackground)
        }
        .background(JourneyVisual.pageBackground.ignoresSafeArea())
        .interactiveDismissDisabled(isMoving)
        .task { await load() }
        .alert("booking.move.failed".localized, isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("common.ok".localized) { problem = nil }
        } message: { Text(problem ?? "") }
    }

    /// Sweezy tells customers with an account by itself; the others have to be called.
    private var hasAccount: Bool { store.client(of: booking)?.customerUserID != nil }

    @ViewBuilder private var free: some View {
        VStack(alignment: .leading, spacing: 12) {
            BusinessSubtitle(text: "bm.lead.free".localized)
            if let slots {
                if slots.isEmpty {
                    Text("bm.move.no_slots".localized).font(.system(size: 15)).foregroundStyle(JourneyVisual.secondaryText)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(slots) { tile($0.startsAt) }
                    }
                }
            } else if hasFailed {
                HStack {
                    Text("booking.slots.failed".localized).font(.system(size: 15)).foregroundStyle(JourneyVisual.secondaryText)
                    Spacer(minLength: 8)
                    BusinessRoundButton(icon: "arrow.clockwise", label: "bm.retry".localized) { Task { await load() } }
                }
            } else {
                ProgressView().tint(JourneyVisual.primaryText).frame(maxWidth: .infinity).padding(24)
            }
        }
    }

    private func tile(_ start: Date) -> some View {
        let isOn = chosen == start
        return Button { chosen = isOn ? nil : start } label: {
            VStack(spacing: 2) {
                Text("\(BusinessText.shortWeekday(start)), \(BusinessText.dayNumber(start))").font(.system(size: 14)).foregroundStyle(isOn ? BusinessInk.ink.opacity(0.75) : JourneyVisual.secondaryText)
                Text(BusinessText.time(start)).font(.system(size: 20, weight: .black)).monospacedDigit()
            }
            .foregroundStyle(isOn ? BusinessInk.ink : JourneyVisual.primaryText)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 66)
            .background(isOn ? JourneyVisual.lime : JourneyVisual.pageBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(isOn ? JourneyVisual.lime : JourneyVisual.softBorder, lineWidth: 2))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.95, hapticStyle: .light))
        .accessibilityLabel(BusinessText.slot(start))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var anyTime: some View {
        VStack(alignment: .leading, spacing: 10) {
            BusinessSubtitle(text: "bm.move.other".localized)
            DatePicker("bm.move.other".localized, selection: $other, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                .labelsHidden()
                .tint(JourneyVisual.accentText)
                .frame(minHeight: 44)
                .onChange(of: other) { _, date in chosen = date }
                .accessibilityIdentifier("business.move.other")
            if let clash {
                BusinessFormNote(
                    text: "business.booking.clash".localized(with: clash.customerName, "\(BusinessText.time(clash.startsAt))–\(BusinessText.time(clash.endsAt))"),
                    isWarning: true
                )
            }
        }
    }

    private func load() async {
        hasFailed = false
        do {
            let found = try await BusinessProAPI.freeSlots(serviceID: booking.serviceID, limit: 12, perDay: 3)
            // A free time can be too short for a visit that was made longer by hand.
            slots = found.filter { $0.startsAt != booking.startsAt && Self.clash(at: $0.startsAt, moving: booking, among: store.bookings) == nil }
        } catch {
            if !Task.isCancelled { hasFailed = true }
        }
    }

    private func move() {
        guard let chosen else { return }
        isMoving = true
        Task {
            defer { isMoving = false }
            if let problem = await store.move(booking, to: chosen) {
                self.problem = problem
                slots = nil
                self.chosen = nil
                await load()
            } else {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                dismiss()
            }
        }
    }
}
