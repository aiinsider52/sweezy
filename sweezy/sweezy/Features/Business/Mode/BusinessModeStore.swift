import SwiftUI
import Combine

enum BusinessTab: Int, CaseIterable, Identifiable {
    case today, inbox, calendar, place, cabinet

    var id: Int { rawValue }
    var title: String { "bm.tab.\(self)".localized }
    var icon: String {
        switch self {
        case .today: return "sun.max"
        case .inbox: return "bubble.left"
        case .calendar: return "calendar"
        case .place: return "mappin.and.ellipse"
        case .cabinet: return "storefront"
        }
    }
}

/// One account, two modes: the usual app and the owner's side with its own menu.
/// Holds which mode is on and everything the business screens show.
@MainActor
final class BusinessModeStore: ObservableObject {
    enum Stage: Equatable {
        /// Not asked yet, or the server could not be reached.
        case unknown
        case none, draft, review, rejected, suspended, approved
    }

    /// The full-screen moment between the two modes.
    struct Wipe: Equatable, Identifiable {
        let id = UUID()
        let toBusiness: Bool
        let duration: Double
        /// Where the switch was touched; the circle opens from there.
        let origin: CGPoint
    }

    /// The editors of the business workspace save through this model.
    let model = BusinessProViewModel()
    let growth = BusinessGrowthModel()

    @Published private(set) var isBusiness = false
    @Published private(set) var wipe: Wipe?
    @Published private(set) var stage = Stage.unknown
    @Published var tab = BusinessTab.today
    @Published var openLeadID: String?
    /// The customer who has just been booked walks into the shop on the next visit to the home page.
    @Published var guestEntering: BusinessLead?
    @Published private(set) var bookings: [BusinessBooking] = []
    /// `nil` while the server does not know about closed days yet.
    @Published private(set) var closedDays: Set<String>?
    @Published private(set) var week: BusinessStats?
    @Published private(set) var listings: [ServiceListing] = []
    @Published private(set) var isLoading = false
    /// The last question about the page got no answer.
    @Published private(set) var isOffline = false
    @Published var notice: String?
    /// Times already offered in a chat, so "book it" is one tap when the customer agrees.
    var offers: [String: BusinessBookingSlot] = [:] {
        didSet {
            guard let userID, offers != oldValue else { return }
            UserDefaults.standard.set(try? JSONEncoder().encode(offers), forKey: Self.offersKey(userID))
        }
    }
    /// Answers of someone who left the registration halfway.
    var unfinishedPage: BusinessProfilePayload?

    private var userID: String?
    private var forwarding: Set<AnyCancellable> = []
    private var switching: Task<Void, Never>?

    init() {
        for change in [model.objectWillChange, growth.objectWillChange] {
            change.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &forwarding)
        }
    }

    var profile: BusinessProfile? { model.profile }
    var name: String { profile?.displayName ?? "" }
    var category: BusinessCategory { BusinessCategory(rawValue: profile?.category ?? "") ?? .other }
    var hasBusiness: Bool { ![.none, .unknown].contains(stage) }
    var isGuest: Bool { userID == nil }

    // MARK: Account

    /// Called on launch and whenever someone signs in or out.
    func follow(account id: String?) {
        guard id != userID else { return }
        // A guest who came for the business side and has just signed in goes on there.
        let goesOn = userID == nil && id != nil && isBusiness
        userID = id
        switching?.cancel()
        wipe = nil
        openLeadID = nil
        guestEntering = nil
        bookings = []
        closedDays = nil
        week = nil
        listings = []
        unfinishedPage = nil
        // People answer hours later: the offered time outlives a restart, but not itself.
        let kept = id.flatMap { UserDefaults.standard.data(forKey: Self.offersKey($0)) }
        offers = (kept.flatMap { try? JSONDecoder().decode([String: BusinessBookingSlot].self, from: $0) } ?? [:]).filter { $0.value.startsAt > Date() }
        stage = .unknown
        isOffline = false
        tab = .today
        model.profile = nil
        model.dashboard = nil
        model.leads = []
        model.services = []
        model.availability = []
        model.clients = []
        model.quickReplies = []
        isBusiness = goesOn || id.map { UserDefaults.standard.bool(forKey: Self.modeKey($0)) } ?? false
        if isBusiness { Task { await load() } }
    }

    private static func modeKey(_ id: String) -> String { "business.mode.\(id)" }
    private static func offersKey(_ id: String) -> String { "business.offers.\(id)" }

    private func remember() {
        guard let userID else { return }
        // Someone who only looked at the invitation wakes up in the usual app.
        UserDefaults.standard.set(isBusiness && hasBusiness, forKey: Self.modeKey(userID))
    }

    // MARK: Switching

    private static let seenKey = "business.mode.seen"

    func switchMode(toBusiness: Bool, from origin: CGPoint, animated: Bool) {
        guard wipe == nil, isBusiness != toBusiness else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        guard animated else {
            setMode(toBusiness)
            return
        }
        let isFirst = !UserDefaults.standard.bool(forKey: Self.seenKey)
        if toBusiness { UserDefaults.standard.set(true, forKey: Self.seenKey) }
        let duration = toBusiness ? (isFirst ? 1.75 : 1.0) : 0.76
        wipe = Wipe(toBusiness: toBusiness, duration: duration, origin: origin)
        switching = Task {
            // The page behind changes while the wipe covers it.
            try? await Task.sleep(for: .seconds(duration * 0.74))
            guard !Task.isCancelled else { return }
            setMode(toBusiness)
            try? await Task.sleep(for: .seconds(duration * 0.26))
            guard !Task.isCancelled else { return }
            wipe = nil
        }
    }

    private func setMode(_ business: Bool) {
        isBusiness = business
        tab = .today
        openLeadID = nil
        remember()
        if business { Task { await load() } }
    }

    /// A push or a link that belongs to the usual app: go there without the show.
    func leaveQuietly() {
        guard isBusiness else { return }
        switching?.cancel()
        wipe = nil
        setMode(false)
    }

    // MARK: Loading

    /// Just enough for the card in the profile: the page and how many people are waiting.
    func peek() async {
        guard userID != nil, !isLoading else { return }
        do {
            let dashboard = try await BusinessProAPI.dashboard()
            model.dashboard = dashboard
            model.profile = dashboard.profile
            model.leads = dashboard.leads
            updateStage()
        } catch let error as NSError where error.code == 404 {
            stage = .none
        } catch {}
    }

    func load() async {
        guard userID != nil else { return }
        // A message that arrives in the middle of loading is picked up by one more round.
        guard !isLoading else { return needsReload = true }
        isLoading = true
        repeat {
            needsReload = false
            await fetch()
        } while needsReload
        isLoading = false
    }

    private func fetch() async {
        guard let owner = userID else { return }
        await model.load()
        guard owner == userID else { return }
        if model.profile == nil {
            stage = model.error == nil ? .none : .unknown
            isOffline = stage == .unknown
            model.error = nil
            return
        }
        isOffline = false
        updateStage()
        remember()
        let calendar = Calendar.current, today = calendar.startOfDay(for: Date())
        async let leads = BusinessProAPI.leads()
        async let agenda = BusinessProAPI.bookings(from: today.addingTimeInterval(-31 * 86_400), to: today.addingTimeInterval(125 * 86_400))
        async let closed = BusinessProAPI.closedDays()
        async let stats = BusinessProAPI.stats(days: 7)
        async let mine = APIClient.fetchMyListings()
        async let grown: Void = growth.load(isClub: model.profile?.businessKind == .club)
        if let leads = try? await leads { model.leads = leads }
        if let agenda = try? await agenda { bookings = agenda }
        closedDays = (try? await closed).map(Set.init)
        week = (try? await stats) ?? week
        listings = (try? await mine) ?? listings
        await grown
    }

    private var needsReload = false

    private func updateStage() {
        switch profile?.status {
        case nil: stage = .none
        case "approved": stage = .approved
        case "pending": stage = .review
        case "rejected": stage = .rejected
        case "suspended": stage = .suspended
        default: stage = .draft
        }
    }

    // MARK: Page

    /// Saves the page and, when the server wants another look at it, sends it for review again.
    func savePage(_ payload: BusinessProfilePayload) async -> Bool {
        do {
            var saved = try await BusinessProAPI.saveProfile(payload)
            if saved.status == "draft" { saved = try await BusinessProAPI.submitProfile() }
            model.profile = saved
            updateStage()
            remember()
            return true
        } catch {
            notice = error.localizedDescription
            return false
        }
    }

    /// The three things worth doing while the page is being checked.
    var hasServices: Bool { !model.services.isEmpty }
    var hasHours: Bool { model.availability.contains(where: \.isActive) }
    var hasPhoto: Bool { profile?.logoURL != nil || profile?.coverURL != nil }
    var preparedSteps: Int { [hasServices, hasHours, hasPhoto].filter { $0 }.count }

    var shareText: String { "business.page.share_text".localized(with: name, profile?.city ?? "") }

    // MARK: Leads

    /// The queue at the door: whoever has waited longest stands first.
    var newLeads: [BusinessLead] { sorted(model.leads.filter { $0.status == "new" }).reversed() }
    var activeLeads: [BusinessLead] { sorted(model.leads.filter { ["replied", "qualifying", "quoted"].contains($0.status) }) }
    var bookedLeads: [BusinessLead] { sorted(model.leads.filter { ["booked", "completed"].contains($0.status) }) }

    private func sorted(_ leads: [BusinessLead]) -> [BusinessLead] {
        leads.sorted { ($0.lastMessageAt ?? $0.updatedAt) > ($1.lastMessageAt ?? $1.updatedAt) }
    }

    var leadsThisWeek: Int {
        let start = Calendar.current.startOfDay(for: Date()).addingTimeInterval(-6 * 86_400)
        return model.leads.count { $0.createdAt >= start }
    }

    /// The colour of a person stays theirs wherever they stand; neighbours in time never share one.
    func tint(of lead: BusinessLead) -> Int {
        model.leads.count { ($0.createdAt, $0.id) < (lead.createdAt, lead.id) }
    }

    func service(of lead: BusinessLead) -> BusinessServiceItem? {
        if let id = lead.serviceID { return model.services.first { $0.id == id } }
        // A chat about a listing: the service with the same listing, or the only one there is.
        return model.services.first { $0.title == lead.subject } ?? (model.services.count == 1 ? model.services.first : nil)
    }

    func booking(of lead: BusinessLead) -> BusinessBooking? {
        bookings.last { $0.leadID == lead.id && ["requested", "confirmed", "completed"].contains($0.status) }
    }

    func setStatus(_ status: String, of lead: BusinessLead) async {
        do {
            replace(try await BusinessProAPI.updateLead(id: lead.id, payload: BusinessLeadUpdatePayload(status: status)))
        } catch { notice = error.localizedDescription }
    }

    /// Our own answer is out: the server notices it by itself, the list should not wait for that.
    func markAnswered(_ lead: BusinessLead, with text: String) {
        guard var updated = model.leads.first(where: { $0.id == lead.id }) else { return }
        if updated.status == "new" { updated.status = "replied" }
        updated.lastMessage = text
        updated.lastMessageMine = true
        updated.lastMessageAt = Date()
        replace(updated)
    }

    private func replace(_ lead: BusinessLead) {
        if let index = model.leads.firstIndex(where: { $0.id == lead.id }) { model.leads[index] = lead }
    }

    // MARK: Bookings

    func book(_ lead: BusinessLead, slot: BusinessBookingSlot, service: BusinessServiceItem?) async -> BusinessBooking? {
        var payload = BusinessBookingPayload()
        payload.leadID = lead.id
        payload.serviceID = service?.id
        payload.customerName = lead.customerName
        payload.startsAt = slot.startsAt
        payload.endsAt = slot.endsAt
        payload.status = "confirmed"
        payload.priceCents = service?.priceCents
        if let service { payload.currency = service.currency }
        payload.location = service?.deliveryMode == "remote" ? nil : profile?.address
        do {
            let booking = try await BusinessProAPI.createBooking(payload)
            bookings.append(booking)
            if var updated = model.leads.first(where: { $0.id == lead.id }) {
                updated.status = "booked"
                updated.desiredAt = booking.startsAt
                replace(updated)
            }
            guestEntering = lead
            return booking
        } catch {
            notice = (error as NSError).code == 409 ? "bm.lead.slot_taken".localized : error.localizedDescription
            return nil
        }
    }

    func setStatus(_ status: String, of booking: BusinessBooking) async {
        do {
            let updated = try await BusinessProAPI.updateBooking(id: booking.id, status: status)
            if let index = bookings.firstIndex(where: { $0.id == booking.id }) { bookings[index] = updated }
            // The talk goes on: free times are offered again.
            if status == "cancelled", let lead = model.leads.first(where: { $0.id == booking.leadID }), lead.status == "booked" {
                await setStatus("replied", of: lead)
            }
        } catch { notice = error.localizedDescription }
    }

    func bookings(on day: Date) -> [BusinessBooking] {
        bookings
            .filter { Calendar.current.isDate($0.startsAt, inSameDayAs: day) && !["cancelled", "no_show"].contains($0.status) }
            .sorted { $0.startsAt < $1.startsAt }
    }

    // MARK: Days off

    static let dayKey: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    func isClosed(_ day: Date) -> Bool { closedDays?.contains(Self.dayKey.string(from: day)) == true }

    /// Whether the weekly hours cover that weekday at all.
    func isWorking(_ day: Date) -> Bool {
        let weekday = (Calendar.current.component(.weekday, from: day) + 5) % 7
        return model.availability.contains { $0.isActive && $0.weekday == weekday }
    }

    func setDays(_ days: [Date], closed: Bool) async {
        let keys = days.map(Self.dayKey.string(from:)), before = closedDays
        // The snow falls at once; if the server refuses, it melts again.
        closedDays = closed ? (before ?? []).union(keys) : (before ?? []).subtracting(keys)
        do {
            closedDays = Set(try await BusinessProAPI.setDays(keys, closed: closed))
        } catch {
            closedDays = before
            notice = error.localizedDescription
        }
    }
}
