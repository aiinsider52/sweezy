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
    /// The card of a customer, opened from a booking.
    @Published var openClient: BusinessClientLink?
    /// Words prepared for one conversation, waiting for it to open.
    var prepared: (leadID: String, text: String)?
    /// From a push: the calendar turns to the day of this booking, the cabinet opens this list.
    @Published var openBookingID: String?
    @Published var openPage: BusinessCabinetPage?
    /// The customer who has just been booked walks into the shop on the next visit to the home page.
    @Published var guestEntering: BusinessLead?
    @Published private(set) var bookings: [BusinessBooking] = [] {
        didSet {
            // One that holds a time wins over a later one that was cancelled.
            bookingByLead = Dictionary(bookings.compactMap { booking in booking.leadID.map { ($0, booking) } }) { one, other in
                Self.isKept(one) && !Self.isKept(other) ? one : other
            }
        }
    }
    private var bookingByLead: [String: BusinessBooking] = [:]
    /// `nil` while the server does not know about closed days yet.
    @Published private(set) var closedDays: Set<String>?
    @Published private(set) var week: BusinessStats?
    @Published private(set) var listings: [ServiceListing] = []
    @Published private(set) var isLoading = false
    /// The last question about the page got no answer.
    @Published private(set) var isOffline = false
    /// When the server last answered. While it is silent, the screens show what was saved then.
    @Published private(set) var savedAt: Date?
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
        // Signing out leaves nobody's visits or customers on the phone.
        if userID != nil { BusinessSavedCopy.removeAll() }
        userID = id
        switching?.cancel()
        wipe = nil
        openLeadID = nil
        openBookingID = nil
        openPage = nil
        openClient = nil
        prepared = nil
        guestEntering = nil
        unfinishedPage = nil
        // People answer hours later: the offered time outlives a restart, but not itself.
        let kept = id.flatMap { UserDefaults.standard.data(forKey: Self.offersKey($0)) }
        offers = (kept.flatMap { try? JSONDecoder().decode([String: BusinessBookingSlot].self, from: $0) } ?? [:]).filter { $0.value.startsAt > Date() }
        stage = .unknown
        isOffline = false
        tab = .today
        forget()
        if let id { showSaved(of: id) }
        isBusiness = goesOn || id.map { UserDefaults.standard.bool(forKey: Self.modeKey($0)) } ?? false
        if isBusiness { Task { await load() } }
    }

    /// Everything the server has told about a business. Nothing of it may be seen by the next account on this phone.
    private func forget() {
        savedAt = nil
        bookings = []
        closedDays = nil
        week = nil
        listings = []
        model.profile = nil
        model.dashboard = nil
        model.leads = []
        model.bookings = []
        model.services = []
        model.availability = []
        model.clients = []
        model.quickReplies = []
        model.team = []
        model.documents = []
        model.aiSettings = .empty
        model.error = nil
        growth.plan = nil
        growth.stats = nil
        growth.offers = []
        growth.reviews = []
        growth.clubMembers = []
        growth.myClubs = []
        growth.error = nil
    }

    /// The answers were asked for by somebody who has signed out since. The models have taken them already.
    private func dropAnswers() {
        forget()
        guard let userID else { return }
        showSaved(of: userID)
        needsReload = true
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
        openClient = nil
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
        guard let owner = userID, !isLoading else { return }
        do {
            let dashboard = try await BusinessProAPI.dashboard()
            guard owner == userID else { return }
            model.dashboard = dashboard
            model.profile = dashboard.profile
            model.leads = dashboard.leads
            updateStage()
        } catch let error as NSError where error.code == 404 {
            if owner == userID { stage = .none }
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
        let asked = changes
        await model.load()
        guard owner == userID else { return dropAnswers() }
        if model.profile == nil {
            stage = model.error == nil ? .none : .unknown
            isOffline = stage == .unknown
            model.error = nil
            if stage == .none { BusinessSavedCopy.remove(.workday, for: owner) }
            return
        }
        // Nobody sees this alert behind the business screens; the note about the saved copy says it.
        model.error = nil
        updateStage()
        remember()
        let calendar = Calendar.current, today = calendar.startOfDay(for: Date())
        async let leads = BusinessProAPI.leads()
        async let agenda = BusinessProAPI.bookings(from: today.addingTimeInterval(-31 * 86_400), to: today.addingTimeInterval(125 * 86_400))
        async let closed = BusinessProAPI.closedDays()
        async let stats = BusinessProAPI.stats(days: 7)
        async let mine = APIClient.fetchMyListings()
        async let grown: Void = growth.load(isClub: model.profile?.businessKind == .club)
        let newLeads = try? await leads, newAgenda = try? await agenda, newClosed = try? await closed
        let newWeek = try? await stats, newListings = try? await mine
        await grown
        guard owner == userID else { return dropAnswers() }
        // A visit was booked or moved while these answers were on the way, and they do not know it yet.
        guard asked == changes else { return needsReload = true }
        model.leads = newLeads ?? model.leads
        bookings = newAgenda ?? bookings
        closedDays = newClosed.map(Set.init) ?? closedDays
        week = newWeek ?? week
        listings = newListings ?? listings
        isOffline = newLeads == nil && newAgenda == nil
        if newLeads != nil && newAgenda != nil {
            savedAt = Date()
            save()
        }
    }

    private var needsReload = false
    /// Counts what was changed from this phone.
    private var changes = 0

    // MARK: Without a connection

    private func showSaved(of id: String) {
        guard let saved = BusinessSavedCopy.read(.workday, for: id, as: BusinessWorkday.self) else { return }
        let day = saved.content
        model.profile = day.profile
        model.clients = day.clients
        model.services = day.services
        model.availability = day.availability
        model.leads = day.leads
        bookings = day.bookings
        closedDays = day.closedDays.map(Set.init)
        savedAt = saved.savedAt
        updateStage()
    }

    /// Called after every answer of the server that changed something here.
    private func save() {
        changes += 1
        guard let userID, let profile, let savedAt else { return }
        BusinessSavedCopy.save(
            BusinessWorkday(
                profile: profile, bookings: bookings, clients: model.clients, services: model.services,
                availability: model.availability, leads: Array(sorted(model.leads).prefix(100)), closedDays: closedDays.map { $0.sorted() }
            ),
            as: .workday, for: userID, at: savedAt
        )
    }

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
    var newLeads: [BusinessLead] { leads(in: .new).reversed() }
    var activeLeads: [BusinessLead] { leads(in: .active) }
    var bookedLeads: [BusinessLead] { leads(in: .booked) }
    /// Nothing came of it, or it was cancelled. Kept in sight, so a wrong tap can be taken back.
    var closedLeads: [BusinessLead] { leads(in: .closed) }

    private func leads(in group: BusinessLeadGroup) -> [BusinessLead] { sorted(model.leads.filter { self.group(of: $0) == group }) }

    func group(of lead: BusinessLead) -> BusinessLeadGroup { BusinessLeadGroup(lead, booking: bookingByLead[lead.id]) }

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
        bookingByLead[lead.id].flatMap { Self.isKept($0) ? $0 : nil }
    }

    private static func isKept(_ booking: BusinessBooking) -> Bool { ["requested", "confirmed", "completed"].contains(booking.status) }

    /// Whose turn it is, or when they come.
    func state(of lead: BusinessLead) -> String? { BusinessLeadState(lead, booking: bookingByLead[lead.id]).text }

    func setStatus(_ status: String, of lead: BusinessLead) async {
        do {
            replace(try await BusinessProAPI.updateLead(id: lead.id, payload: BusinessLeadUpdatePayload(status: status)))
            save()
        } catch { notice = BusinessText.problem(error) }
    }

    /// "Done" in a conversation finishes the visit too, otherwise it would never be counted.
    func finish(_ lead: BusinessLead) async {
        if let booking = booking(of: lead), booking.status == "confirmed" {
            await setStatus("completed", of: booking)
        } else {
            await setStatus("completed", of: lead)
        }
    }

    /// Our own answer is out: the server notices it by itself, the list should not wait for that.
    func markAnswered(_ lead: BusinessLead, with text: String) {
        guard var updated = model.leads.first(where: { $0.id == lead.id }) else { return }
        // The server puts "new" on "replied" by itself. Whoever came back after a visit or a "no deal" is taken along here.
        let cameBack = updated.status != "new" && [.new, .closed].contains(group(of: updated))
        if updated.status == "new" || cameBack { updated.status = "replied" }
        updated.lastMessage = text
        updated.lastMessageMine = true
        updated.lastMessageAt = Date()
        replace(updated)
        if cameBack { Task { await setStatus("replied", of: updated) } }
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
            save()
            return booking
        } catch {
            notice = (error as NSError).code == 409 ? "bm.lead.slot_taken".localized : BusinessText.problem(error)
            return nil
        }
    }

    @discardableResult
    func setStatus(_ status: String, of booking: BusinessBooking) async -> Bool {
        do {
            put(try await BusinessProAPI.updateBooking(id: booking.id, status: status))
        } catch {
            notice = BusinessText.problem(error)
            return false
        }
        if let lead = model.leads.first(where: { $0.id == booking.leadID }) {
            // Cancelled, or nobody came: the talk goes on and free times are offered again.
            if ["cancelled", "no_show"].contains(status), lead.status == "booked" { await setStatus("replied", of: lead) }
            // Whoever is waiting for an answer keeps waiting, visit or not.
            if status == "completed", !["new", "completed"].contains(lead.status) { await setStatus("completed", of: lead) }
        }
        return true
    }

    /// Answers with what went wrong, or nothing when the visit has moved.
    func move(_ booking: BusinessBooking, to start: Date) async -> String? {
        let end = start.addingTimeInterval(booking.endsAt.timeIntervalSince(booking.startsAt))
        do {
            put(try await BusinessProAPI.moveBooking(id: booking.id, startsAt: start, endsAt: end))
            if let index = model.leads.firstIndex(where: { $0.id == booking.leadID }) { model.leads[index].desiredAt = start }
            return nil
        } catch {
            return (error as NSError).code == 409 ? "bm.lead.slot_taken".localized : BusinessText.problem(error)
        }
    }

    private func put(_ booking: BusinessBooking) {
        guard let index = bookings.firstIndex(where: { $0.id == booking.id }) else { return }
        bookings[index] = booking.named(like: bookings[index])
        save()
    }

    /// Whoever did not come stays on the day, so a wrong tap can be taken back.
    func bookings(on day: Date) -> [BusinessBooking] {
        bookings
            .filter { Calendar.current.isDate($0.startsAt, inSameDayAs: day) && $0.status != "cancelled" }
            .sorted { $0.startsAt < $1.startsAt }
    }

    // MARK: Customers

    func client(of booking: BusinessBooking) -> BusinessClientItem? { model.clients.first { $0.id == booking.clientID } }

    /// The conversation a customer can be answered in: the latest one that has a chat behind it.
    func lead(of client: BusinessClientItem) -> BusinessLead? {
        let booked = Set(bookings.filter { $0.clientID == client.id }.compactMap(\.leadID))
        return sorted(model.leads.filter { lead in
            lead.conversationID != nil && (booked.contains(lead.id) || (lead.customerUserID != nil && lead.customerUserID == client.customerUserID))
        }).first
    }

    /// Answers with what went wrong, or nothing when the card is saved.
    func update(_ client: BusinessClientItem, with changes: BusinessClientChanges) async -> String? {
        do {
            let updated = try await BusinessProAPI.updateClient(id: client.id, payload: changes)
            if let index = model.clients.firstIndex(where: { $0.id == client.id }) { model.clients[index] = updated }
            save()
            return nil
        } catch { return BusinessText.problem(error) }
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
        let keys = days.map(Self.dayKey.string(from:)), before = closedDays, owner = userID
        // The snow falls at once; if the server refuses, it melts again.
        closedDays = closed ? (before ?? []).union(keys) : (before ?? []).subtracting(keys)
        do {
            let answer = try await BusinessProAPI.setDays(keys, closed: closed)
            guard owner == userID else { return }
            closedDays = Set(answer)
            save()
        } catch {
            guard owner == userID else { return }
            closedDays = before
            notice = BusinessText.problem(error)
        }
    }
}

/// Where a conversation stands in the owner's list.
enum BusinessLeadGroup: Int, CaseIterable {
    case new, active, booked, closed

    var title: String { "bm.inbox.\(self)".localized }

    /// `booking` is the last visit that came out of the conversation, a cancelled one included.
    init(_ lead: BusinessLead, booking: BusinessBooking?, now: Date = Date()) {
        let isCancelled = booking.map { ["cancelled", "no_show"].contains($0.status) } ?? false
        let isAhead = booking.map { ["requested", "confirmed"].contains($0.status) && $0.endsAt > now } ?? false
        switch lead.status {
        case "new": self = .new
        // Someone who writes again after the visit is over, or after "no deal", is waiting like everybody else.
        case "booked", "completed":
            let visit = isCancelled ? nil : booking?.endsAt ?? lead.desiredAt
            self = Self.wroteAgain(lead, after: visit, now: now) ? .new : isCancelled ? .active : .booked
        case "lost", "cancelled": self = Self.wroteAgain(lead, after: nil, now: now) ? .new : .closed
        // A question about a visit that is still ahead was answered: the visit is what counts.
        default: self = isAhead ? .booked : .active
        }
    }

    private static func wroteAgain(_ lead: BusinessLead, after visit: Date?, now: Date) -> Bool {
        guard lead.lastMessageMine == false, let wrote = lead.lastMessageAt else { return false }
        if let visit, visit > now { return false }
        return wrote > max(lead.updatedAt, visit ?? .distantPast)
    }
}

/// A customer's card as a place to go to.
struct BusinessClientLink: Identifiable, Hashable { let id: String }
