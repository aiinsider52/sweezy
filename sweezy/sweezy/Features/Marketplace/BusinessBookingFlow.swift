import SwiftUI

struct BusinessBookingFlow: View {
    @Environment(\.dismiss) private var dismiss
    let profile: PublicBusinessProfile
    let listingID: String

    @State private var selectedServiceID: String
    @State private var selectedDay = Calendar.current.startOfDay(for: Date().addingTimeInterval(86_400))
    @State private var slots: [BusinessBookingSlot] = []
    @State private var selectedSlot: BusinessBookingSlot?
    @State private var notes = ""
    @State private var loading = false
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
                        dayPicker
                        slotPicker
                        notesField
                        confirmation
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 36)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .task(id: "\(selectedServiceID)-\(selectedDay.timeIntervalSince1970)") { await loadSlots() }
            .alert("Запис надіслано".localized, isPresented: Binding(get: { booked != nil }, set: { if !$0 { booked = nil } })) {
                Button("Готово".localized) { dismiss() }
            } message: {
                Text("Бізнес отримав заявку. Після підтвердження статус оновиться у Sweezy.".localized)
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
            sectionLabel("1 · Послуга".localized)
            ForEach(profile.services) { service in
                Button {
                    selectedServiceID = service.id
                    selectedSlot = nil
                } label: {
                    HStack(spacing: 13) {
                        Image(systemName: service.id == selectedServiceID ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(service.id == selectedServiceID ? JourneyVisual.lime : JourneyVisual.primaryText)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(service.title).font(.headline).foregroundStyle(JourneyVisual.primaryText)
                            Text("%@ хв · %@".localized(with: "\(service.durationMinutes)", "\(service.priceText)")).font(.caption).foregroundStyle(JourneyVisual.secondaryText)
                        }
                        Spacer()
                    }
                    .padding(15)
                    .background(.white.opacity(service.id == selectedServiceID ? 0.09 : 0.045), in: RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).stroke(service.id == selectedServiceID ? JourneyVisual.lime.opacity(0.55) : .white.opacity(0.08)))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var dayPicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionLabel("2 · День".localized)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 9) {
                    ForEach(nextDays, id: \.self) { day in
                        Button {
                            selectedDay = day
                            selectedSlot = nil
                        } label: {
                            VStack(spacing: 5) {
                                Text(day.formatted(.dateTime.weekday(.abbreviated).locale(AppLanguage.current.locale))).font(.caption2.bold())
                                Text(day.formatted(.dateTime.day().locale(AppLanguage.current.locale))).font(.title3.weight(.black))
                            }
                            .foregroundStyle(Calendar.current.isDate(day, inSameDayAs: selectedDay) ? .black : JourneyVisual.primaryText)
                            .frame(width: 58, height: 66)
                            .background(Calendar.current.isDate(day, inSameDayAs: selectedDay) ? JourneyVisual.lime : .white.opacity(0.07), in: RoundedRectangle(cornerRadius: 17))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var slotPicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionLabel("3 · Час".localized)
            if loading {
                ProgressView().tint(JourneyVisual.lime).frame(maxWidth: .infinity).padding(24)
            } else if slots.isEmpty {
                Text("На цей день вільних слотів немає.".localized)
                    .font(.subheadline)
                    .foregroundStyle(JourneyVisual.secondaryText)
                    .frame(maxWidth: .infinity)
                    .padding(22)
                    .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 18))
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 9)], spacing: 9) {
                    ForEach(slots) { slot in
                        Button {
                            selectedSlot = slot
                        } label: {
                            Text(slot.startsAt.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: AppLanguage.current.locale)))
                                .font(.subheadline.bold())
                                .foregroundStyle(selectedSlot == slot ? .black : JourneyVisual.primaryText)
                                .frame(maxWidth: .infinity)
                                .frame(height: 46)
                                .background(selectedSlot == slot ? JourneyVisual.lime : .white.opacity(0.07), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var notesField: some View {
        VStack(alignment: .leading, spacing: 9) {
            sectionLabel("4 · Коментар".localized)
            TextField("Що бізнесу варто знати?".localized, text: $notes, axis: .vertical)
                .lineLimit(3...6)
                .foregroundStyle(JourneyVisual.primaryText)
                .padding(15)
                .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 17))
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
            Text("Запис підтверджує власник. Скасувати можна у Sweezy.".localized)
                .font(.caption2)
                .foregroundStyle(JourneyVisual.secondaryText)
                .multilineTextAlignment(.center)
        }
        .padding(16)
        .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(JourneyVisual.lime.opacity(0.2)))
    }

    private var nextDays: [Date] {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: Date().addingTimeInterval(86_400))
        return (0..<14).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    private var selectedService: BusinessServiceItem? {
        profile.services.first(where: { $0.id == selectedServiceID })
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased()).font(.caption.bold()).tracking(1.5).foregroundStyle(Theme.Colors.textPrimary)
    }

    private func loadSlots() async {
        guard !selectedServiceID.isEmpty else { slots = []; return }
        loading = true
        defer { loading = false }
        do {
            slots = try await BusinessProAPI.publicSlots(userID: profile.userID, serviceID: selectedServiceID, day: selectedDay)
        } catch {
            slots = []
            errorMessage = error.localizedDescription
        }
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
        } catch {
            errorMessage = error.localizedDescription
            await loadSlots()
        }
    }
}
