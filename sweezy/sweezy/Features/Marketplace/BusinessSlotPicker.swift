import SwiftUI

/// Free times of one day. Tapping through the days quickly starts many questions; only the last one may answer.
@MainActor
final class BusinessSlotLoader: ObservableObject {
    enum State: Equatable {
        case loading, failed
        case loaded([BusinessBookingSlot])
    }

    @Published private(set) var state = State.loading
    private var latest = 0

    func load(_ fetch: () async throws -> [BusinessBookingSlot]) async {
        latest += 1
        let mine = latest
        state = .loading
        let answer = try? await fetch()
        // An abandoned question is neither an error nor the answer for the day that is chosen now.
        guard mine == latest, !Task.isCancelled else { return }
        state = answer.map(State.loaded) ?? .failed
    }
}

/// The day, then the time: for a new visit and for moving one.
struct BusinessSlotPicker: View {
    let businessID: String
    let serviceID: String
    let dayTitle: String
    let timeTitle: String
    /// A visit that is being moved: the days around it are offered too, and its own time is not.
    var moving: Date?
    /// Goes up when somebody else was faster and the times have to be asked again.
    var round = 0
    @Binding var selection: BusinessBookingSlot?

    @StateObject private var loader = BusinessSlotLoader()
    @State private var day = Calendar.current.startOfDay(for: Date().addingTimeInterval(86_400))
    @State private var tries = 0

    private struct Question: Equatable {
        let service: String
        let day: Date
        let round: Int
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            days
            times
        }
        .task(id: Question(service: serviceID, day: day, round: round + tries)) {
            guard !serviceID.isEmpty else { return }
            await loader.load { try await BusinessProAPI.publicSlots(userID: businessID, serviceID: serviceID, day: day) }
        }
        .onAppear { if let start { day = start } }
    }

    /// The day of the visit that is being moved, as far as it is offered.
    private var start: Date? {
        guard let moving, let first = offered.first, let last = offered.last else { return nil }
        return min(max(Calendar.current.startOfDay(for: moving), first), last)
    }

    /// Four weeks from tomorrow, further when the visit itself is further away. The server takes bookings for three months.
    private var offered: [Date] {
        let calendar = Calendar.current, start = calendar.startOfDay(for: Date().addingTimeInterval(86_400))
        let ahead = moving.map { (calendar.dateComponents([.day], from: start, to: $0).day ?? 0) + 14 } ?? 0
        return (0..<min(max(28, ahead), 92)).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    private var days: some View {
        VStack(alignment: .leading, spacing: 12) {
            BusinessSlotTitle(text: dayTitle)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 9) {
                        ForEach(offered, id: \.self) { tile($0).id($0) }
                    }
                }
                // The days run on to the edge of the screen instead of stopping at the margin.
                .scrollClipDisabled()
                .frame(height: 66)
                .onAppear { if let start { proxy.scrollTo(start, anchor: .center) } }
            }
        }
    }

    private func tile(_ date: Date) -> some View {
        let isOn = Calendar.current.isDate(date, inSameDayAs: day)
        return Button {
            guard !isOn else { return }
            day = date
            selection = nil
        } label: {
            VStack(spacing: 5) {
                Text(date.formatted(.dateTime.weekday(.abbreviated).locale(AppLanguage.current.locale))).font(.caption2.bold())
                Text(BusinessText.dayNumber(date)).font(.title3.weight(.black))
            }
            .foregroundStyle(isOn ? .black : JourneyVisual.primaryText)
            .frame(width: 58, height: 66)
            .background(isOn ? JourneyVisual.lime : JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 17))
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityLabel("\(BusinessText.weekday(date)), \(BusinessText.dayAndMonth(date))")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var times: some View {
        VStack(alignment: .leading, spacing: 12) {
            BusinessSlotTitle(text: timeTitle)
            switch loader.state {
            case .loading:
                ProgressView().tint(JourneyVisual.accentText).frame(maxWidth: .infinity).padding(24)
            case .failed:
                VStack(spacing: 14) {
                    note("booking.slots.failed".localized)
                    Button("bm.retry".localized) { tries += 1 }
                        .font(.subheadline.bold())
                        .foregroundStyle(JourneyVisual.accentText)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("booking.slots.retry")
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 20)
                .padding(.bottom, 8)
                .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 18))
            case .loaded(let all):
                let slots = all.filter { $0.startsAt != moving }
                if slots.isEmpty {
                    note("На цей день вільних слотів немає.".localized)
                        .frame(maxWidth: .infinity)
                        .padding(22)
                        .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 18))
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 9)], spacing: 9) {
                        ForEach(slots) { time($0) }
                    }
                }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(JourneyVisual.secondaryText).multilineTextAlignment(.center).padding(.horizontal, 12)
    }

    private func time(_ slot: BusinessBookingSlot) -> some View {
        let isOn = selection == slot
        return Button { selection = slot } label: {
            Text(slot.startsAt.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: AppLanguage.current.locale)))
                .font(.subheadline.bold())
                .foregroundStyle(isOn ? .black : JourneyVisual.primaryText)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 46)
                .background(isOn ? JourneyVisual.lime : JourneyVisual.softSurface, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct BusinessSlotTitle: View {
    let text: String
    var body: some View {
        Text(text.uppercased()).font(.caption.bold()).tracking(1.5).foregroundStyle(Theme.Colors.textPrimary).accessibilityAddTraits(.isHeader)
    }
}
