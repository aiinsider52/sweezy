import SwiftUI

struct BusinessBookingFlow: View {
    @Environment(\.dismiss) private var dismiss
    let profile: PublicBusinessProfile
    let listingID: String

    @State private var selectedServiceID: String
    @State private var selectedSlot: BusinessBookingSlot?
    @State private var notes = ""
    @State private var round = 0
    @State private var submitting = false
    @State private var errorMessage: String?
    @State private var booked: BusinessBooking?

    init(profile: PublicBusinessProfile, listingID: String, preferredServiceID: String? = nil) {
        self.profile = profile
        self.listingID = listingID
        let preferred = profile.services.first(where: { $0.id == preferredServiceID })
            ?? profile.services.first(where: { $0.listingID == listingID })
            ?? profile.services.first
        _selectedServiceID = State(initialValue: preferred?.id ?? "")
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.Colors.card.ignoresSafeArea()
                FestivePageLayer()
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 24) {
                        hero
                        servicePicker
                        BusinessSlotPicker(
                            businessID: profile.userID, serviceID: selectedServiceID,
                            dayTitle: "2 · День".localized, timeTitle: "3 · Час".localized,
                            round: round, selection: $selectedSlot
                        )
                        notesField
                        confirmation
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 36)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("common.close".localized)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .alert("Запис надіслано".localized, isPresented: Binding(get: { booked != nil }, set: { if !$0 { booked = nil } })) {
                Button("Готово".localized) { dismiss() }
            } message: {
                Text("booking.sent.text".localized)
            }
            .alert("Не вдалося записатися".localized, isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK") { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "calendar.badge.checkmark")
                    .font(.title2.bold())
                    .foregroundStyle(.black)
                    .frame(width: 54, height: 54)
                    .background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 17))
                Spacer()
                if profile.isVerified {
                    Label("ПЕРЕВІРЕНО".localized, systemImage: "checkmark.seal.fill")
                        .font(.caption2.bold())
                        .foregroundStyle(Theme.Colors.textPrimary)
                }
            }
            Text("Записатися до\n%@".localized(with: "\(profile.displayName)"))
                .font(.system(size: 34, weight: .black, design: .default))
                .foregroundStyle(JourneyVisual.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Text("Обери послугу та вільний час. Заявка потрапить прямо в календар бізнесу.".localized)
                .font(.subheadline)
                .foregroundStyle(JourneyVisual.secondaryText)
        }
        .padding(.top, 10)
    }

    @ViewBuilder private var servicePicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            BusinessSlotTitle(text: "1 · Послуга".localized)
            ForEach(profile.services) { service in
                Button {
                    selectedServiceID = service.id
                    selectedSlot = nil
                } label: {
                    HStack(spacing: 13) {
                        Image(systemName: service.id == selectedServiceID ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(service.id == selectedServiceID ? JourneyVisual.accentStrong : JourneyVisual.primaryText)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(service.title).font(.headline).foregroundStyle(JourneyVisual.primaryText)
                            Text("%@ хв · %@".localized(with: "\(service.durationMinutes)", "\(service.priceText)")).font(.caption).foregroundStyle(JourneyVisual.secondaryText)
                        }
                        Spacer()
                    }
                    .padding(15)
                    .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).stroke(service.id == selectedServiceID ? JourneyVisual.accentStrong : JourneyVisual.softBorder))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(service.id == selectedServiceID ? .isSelected : [])
            }
        }
    }

    private var notesField: some View {
        VStack(alignment: .leading, spacing: 9) {
            BusinessSlotTitle(text: "4 · Коментар".localized)
            TextField("Що бізнесу варто знати?".localized, text: $notes, axis: .vertical)
                .lineLimit(3...6)
                .foregroundStyle(JourneyVisual.primaryText)
                .padding(15)
                .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 17))
        }
    }

    private var confirmation: some View {
        VStack(spacing: 12) {
            if let selectedSlot, let service = selectedService {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(service.title).font(.headline).foregroundStyle(JourneyVisual.primaryText)
                        Text(selectedSlot.startsAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: AppLanguage.current.locale))).font(.caption).foregroundStyle(JourneyVisual.secondaryText)
                    }
                    Spacer()
                    Text(service.priceText).font(.caption.bold()).foregroundStyle(Theme.Colors.textPrimary)
                }
            }
            if let policy = profile.cancellationPolicy?.nilIfBlank {
                VStack(alignment: .leading, spacing: 4) {
                    Text("business.page.cancellation".localized).font(.subheadline.bold()).foregroundStyle(JourneyVisual.primaryText)
                    Text(policy).font(.subheadline).foregroundStyle(JourneyVisual.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("booking.policy")
            }
            Button { Task { await submit() } } label: {
                HStack {
                    if submitting { ProgressView().tint(.black) }
                    Text(submitting ? "Надсилаємо…".localized : "Підтвердити запис".localized).font(.headline)
                    Spacer()
                    Image(systemName: "arrow.right")
                }
                .foregroundStyle(.black)
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity)
                .frame(height: 58)
                .background(JourneyVisual.lime, in: Capsule())
                .festiveSnow(cornerRadius: 29)
            }
            .buttonStyle(.plain)
            .disabled(selectedSlot == nil || submitting)
            .opacity(selectedSlot == nil ? 0.45 : 1)
            Text("booking.before_sending".localized)
                .font(.caption)
                .foregroundStyle(JourneyVisual.secondaryText)
                .multilineTextAlignment(.center)
        }
        .padding(16)
        .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(JourneyVisual.lime.opacity(0.2)))
    }

    private var selectedService: BusinessServiceItem? {
        profile.services.first(where: { $0.id == selectedServiceID })
    }

    private func submit() async {
        guard let selectedSlot else { return }
        submitting = true
        defer { submitting = false }
        do {
            booked = try await BusinessProAPI.requestPublicBooking(
                userID: profile.userID,
                payload: .init(serviceID: selectedServiceID, startsAt: selectedSlot.startsAt, notes: notes)
            )
            MyVisitsStore.shared.booked()
        } catch {
            errorMessage = BusinessText.problem(error)
            // Somebody was faster: show what is left.
            if (error as NSError).code == 409 { self.selectedSlot = nil; round += 1 }
        }
    }
}
