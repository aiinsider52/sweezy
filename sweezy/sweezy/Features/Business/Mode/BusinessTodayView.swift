import SwiftUI

/// The owner's morning: who is waiting at the door, who comes today, and the next step.
struct BusinessTodayView: View {
    @EnvironmentObject private var store: BusinessModeStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.businessScale) private var scale
    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true

    @State private var editor: BusinessEditor?
    @State private var showsPage = false
    @State private var confetti = 0
    @State private var coversClock = false
    @State private var entering: Double = 0
    @State private var guest: BusinessLead?

    private var isApproved: Bool { store.stage == .approved }
    private var isFresh: Bool { isApproved && store.model.leads.isEmpty && store.bookings.isEmpty }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                hero
                VStack(alignment: .leading, spacing: 0) {
                    switch store.stage {
                    case .review: review
                    case .rejected, .suspended: refused
                    default: if isFresh { fresh } else { working }
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.bottom, 28)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .ignoresSafeArea(edges: .top)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y > 70 * scale } action: { _, isUnder in coversClock = isUnder }
        // Once the shop has scrolled away, the clock gets its own calm strip.
        .overlay(alignment: .top) {
            Color.clear.frame(height: 0)
                .background(JourneyVisual.pageBackground.ignoresSafeArea(edges: .top))
                .opacity(coversClock ? 1 : 0)
                .animation(.easeOut(duration: 0.18), value: coversClock)
                .allowsHitTesting(false)
        }
        .background(JourneyVisual.pageBackground.ignoresSafeArea())
        .overlay { ConfettiBurst(trigger: confetti).allowsHitTesting(false) }
        .businessEditor($editor)
        .fullScreenCover(isPresented: $showsPage) { BusinessClientPage() }
        .task { await celebrateOrWelcome() }
    }

    // MARK: The shop

    private var hero: some View {
        ZStack(alignment: .topLeading) {
            if festiveDecor && FestiveSeason.isSeasonNow {
                BusinessHills(landscape: BusinessHills.hero, moves: !reduceMotion)
                    .frame(height: 190)
                    .overlay(alignment: .bottom) {
                        LinearGradient(colors: [JourneyVisual.pageBackground.opacity(0), JourneyVisual.pageBackground], startPoint: .top, endPoint: .bottom).frame(height: 34)
                    }
                    .offset(y: 109 * scale)
                FestiveFlakes(moves: !reduceMotion).frame(height: 303 * scale)
            }
            BusinessShop(
                name: store.name,
                category: store.category,
                address: store.profile?.address,
                lights: lights,
                door: isApproved ? .open : .checking,
                width: 297 * scale,
                ignites: isFresh
            )
            .offset(x: 4 * scale, y: 95 * scale)
            if isFresh {
                SweezyCompanionPicture(pose: .celebrate)
                    .frame(width: 134 * scale)
                    .frame(height: 124 * scale, alignment: .top)
                    .clipped()
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0.8), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                    .businessPop(delay: 0.4)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .offset(x: 6 * scale, y: 172 * scale)
                    .accessibilityHidden(true)
            } else if isApproved {
                queue
            }
            HStack(alignment: .top) {
                BusinessStatusPill(text: status.text, color: status.color)
                Spacer()
                GeometryReader { spot in
                    BusinessRoundButton(icon: "person", label: "bm.back_personal".localized) {
                        let frame = spot.frame(in: .global)
                        store.switchMode(toBusiness: false, from: CGPoint(x: frame.midX, y: frame.midY), animated: !reduceMotion)
                    }
                    .accessibilityIdentifier("business.back")
                }
                .frame(width: 46, height: 46)
            }
            .padding(.horizontal, 20)
            .padding(.top, 66 * scale)
        }
        .frame(height: 303 * scale, alignment: .top)
    }

    private var lights: BusinessShopLights {
        guard !isApproved else { return .lit }
        return BusinessShopLights(sign: true, windows: false, garland: store.preparedSteps)
    }

    private var status: (text: String, color: Color) {
        switch store.stage {
        case .approved: return ("bm.status.live".localized, BusinessInk.live)
        case .rejected: return ("bm.status.rejected".localized, JourneyVisual.coral)
        case .suspended: return ("bm.status.suspended".localized, JourneyVisual.coral)
        default: return ("bm.status.review".localized, BusinessInk.waiting)
        }
    }

    /// At most three people fit in front of the shop; the list below has everybody.
    private var queue: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(store.newLeads.prefix(3).enumerated()), id: \.element.id) { index, lead in
                Button { store.openLeadID = lead.id } label: {
                    BusinessGuest(name: lead.customerName, index: store.tint(of: lead))
                        .background(alignment: .bottom) {
                            Ellipse().fill(.black.opacity(0.14)).frame(width: 30, height: 7).offset(y: 6).blur(radius: 1.5)
                        }
                        .frame(width: 41, height: 52, alignment: .bottom)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .modifier(BusinessJoinQueue(delay: (guest == nil ? 0.15 : 1) + Double(index) * 0.13))
                .offset(x: (262 + CGFloat(index) * 41) * scale, y: 237 * scale)
                .accessibilityLabel("bm.queue.person".localized(with: lead.customerName, BusinessText.ago(lead.lastMessageAt ?? lead.createdAt)))
            }
            if let guest {
                BusinessGuest(name: guest.customerName, index: store.tint(of: guest), bobs: false)
                    .modifier(BusinessWalk(progress: entering, stops: BusinessWalk.enterShop))
                    .offset(x: 262 * scale, y: 249 * scale)
            }
        }
    }

    /// Someone who has just been booked walks in; a page that has just been approved gets its confetti once.
    private func celebrateOrWelcome() async {
        if let booked = store.guestEntering {
            store.guestEntering = nil
            guard !reduceMotion else { return }
            entering = 0
            guest = booked
            try? await Task.sleep(for: .milliseconds(150))
            withAnimation(.easeInOut(duration: 1)) { entering = 1 }
            try? await Task.sleep(for: .seconds(1.1))
            guest = nil
        } else if isFresh, let id = store.profile?.userID, !UserDefaults.standard.bool(forKey: "business.approved.seen.\(id)") {
            UserDefaults.standard.set(true, forKey: "business.approved.seen.\(id)")
            try? await Task.sleep(for: .seconds(1.2))
            confetti += 1
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }

    // MARK: Waiting for the review

    private var review: some View {
        VStack(alignment: .leading, spacing: 0) {
            BusinessHeading(first: "bm.review.title1".localized, marked: "bm.review.title2".localized).padding(.top, 8)
            BusinessReviewLine(sentAt: store.profile?.submittedAt).padding(.top, 22).businessRise(2)
            VStack(alignment: .leading, spacing: 3) {
                BusinessSubtitle(text: "bm.review.meanwhile".localized)
                Text((store.preparedSteps == 3 ? "bm.review.all_lit" : festiveDecor && FestiveSeason.isSeasonNow ? "bm.review.lights" : "bm.review.plain").localized)
                    .font(.system(size: 15))
                    .foregroundStyle(JourneyVisual.secondaryText)
            }
            .padding(.top, 28)
            .businessRise(3)
            VStack(spacing: 0) {
                todo("bm.todo.services", minutes: 2, isDone: store.hasServices) { editor = .service() }
                todo("bm.todo.hours", minutes: 1, isDone: store.hasHours) { editor = .availability }
                todo("bm.todo.photo", minutes: 1, isDone: store.hasPhoto) { editor = .photos }
            }
            .padding(.top, 6)
            .businessRise(4)
        }
    }

    private func todo(_ key: String, minutes: Int, isDone: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                BusinessTick(isOn: isDone)
                Text(key.localized)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(JourneyVisual.primaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(isDone ? "bm.done".localized : "bm.duration.minutes".localized(with: "\(minutes)"))
                    .font(.system(size: 15))
                    .foregroundStyle(JourneyVisual.secondaryText)
            }
            .frame(minHeight: 60)
            .overlay(alignment: .bottom) { BusinessHairline() }
            .contentShape(Rectangle())
        }
        .buttonStyle(CardPressStyle())
        .accessibilityElement(children: .combine)
    }

    // MARK: Refused

    private var refused: some View {
        VStack(alignment: .leading, spacing: 0) {
            let isSuspended = store.stage == .suspended
            BusinessHeading(
                first: (isSuspended ? "bm.suspended.title1" : "bm.rejected.title1").localized,
                marked: (isSuspended ? "bm.suspended.title2" : "bm.rejected.title2").localized
            )
            .padding(.top, 8)
            VStack(alignment: .leading, spacing: 8) {
                Text("bm.rejected.reason".localized).font(.system(size: 15)).foregroundStyle(BusinessInk.onCard)
                Text(store.profile?.rejectionReason ?? (isSuspended ? "bm.suspended.note" : "bm.rejected.note").localized)
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .background(BusinessInk.card, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .festiveSnow(cornerRadius: 26)
            .padding(.top, 26)
            .businessRise(2)
            if !isSuspended {
                BusinessPrimaryButton(title: "bm.rejected.fix".localized, trailingIcon: "arrow.right") { editor = .profile }
                    .padding(.top, 14)
                    .businessRise(3)
                Text("bm.rejected.again".localized)
                    .font(.system(size: 15))
                    .foregroundStyle(JourneyVisual.secondaryText)
                    .padding(.top, 12)
                    .businessRise(4)
            }
        }
    }

    // MARK: Approved, nobody yet

    private var fresh: some View {
        VStack(alignment: .leading, spacing: 0) {
            BusinessHeading(first: "bm.live.title1".localized, marked: "bm.live.title2".localized).padding(.top, 8)
            Text("bm.live.note".localized)
                .font(.system(size: 17))
                .foregroundStyle(JourneyVisual.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
                .businessRise(2)
            VStack(spacing: 10) {
                ShareLink(item: store.shareText) {
                    HStack(spacing: 10) {
                        Image(systemName: "square.and.arrow.up").font(.system(size: 18, weight: .bold))
                        Text("bm.live.share".localized).font(.system(size: 18, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(BusinessInk.ink)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity)
                    .frame(height: 58)
                    .background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .festiveSnow(cornerRadius: 18)
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.965, hapticStyle: .light))
                BusinessSecondaryButton(title: "bm.live.look".localized, icon: "eye") { showsPage = true }
            }
            .padding(.top, 24)
            .businessRise(3)
            VStack(spacing: 0) {
                // Customers write from a listing: without one the page can only be called or booked.
                if store.listings.isEmpty { BusinessRow(icon: "megaphone", swatch: JourneyCategoryPalette.lilac, title: "bm.place.row.listing".localized) { editor = .listing } }
                if !store.hasServices { BusinessRow(icon: "tag", swatch: JourneyCategoryPalette.sand, title: "bm.todo.services".localized) { editor = .service() } }
                if !store.hasHours { BusinessRow(icon: "clock", swatch: JourneyCategoryPalette.teal, title: "bm.todo.hours".localized) { editor = .availability } }
                if !store.hasPhoto { BusinessRow(icon: "camera", swatch: JourneyCategoryPalette.sky, title: "bm.todo.photo".localized) { editor = .photos } }
                BusinessRow(icon: "text.bubble", swatch: JourneyCategoryPalette.lime, title: "bm.cabinet.replies".localized, value: "\(store.model.quickReplies.count)") { editor = .quickReply }
            }
            .padding(.top, 14)
            .businessRise(4)
            weekNumbers
        }
    }

    // MARK: Working day

    private var working: some View {
        let waiting = store.newLeads, today = store.bookings(on: Date())
        return VStack(alignment: .leading, spacing: 0) {
            if waiting.isEmpty {
                BusinessHeading(first: "bm.home.all1".localized, marked: "bm.home.all2".localized).padding(.top, 6)
            } else {
                BusinessHeading(
                    first: BusinessText.plural("bm.home.people", waiting.count),
                    marked: BusinessText.plural("bm.home.wait", waiting.count)
                )
                .padding(.top, 6)
                firstLead(waiting[0]).padding(.top, 24).businessRise(2)
                VStack(spacing: 0) {
                    ForEach(Array(waiting.dropFirst().prefix(4))) { lead in
                        BusinessLeadRow(lead: lead, index: store.tint(of: lead), note: lead.lastMessage ?? lead.notes) { store.openLeadID = lead.id }
                    }
                }
                .padding(.top, 6)
                .businessRise(3)
            }
            VStack(alignment: .leading, spacing: 4) {
                BusinessSubtitle(text: "bm.home.today".localized)
                if today.isEmpty {
                    Text((store.isClosed(Date()) ? "bm.cal.closed" : "bm.home.free").localized)
                        .font(.system(size: 17))
                        .foregroundStyle(JourneyVisual.secondaryText)
                        .padding(.vertical, 12)
                } else {
                    ForEach(today) { BusinessBookingRow(booking: $0) }
                }
            }
            .padding(.top, 28)
            .businessRise(4)
            BusinessHolidayCard().padding(.top, 30)
            weekNumbers
        }
    }

    private func firstLead(_ lead: BusinessLead) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                BusinessGuest(name: lead.customerName, index: store.tint(of: lead), size: 48, hatSize: 42)
                VStack(alignment: .leading, spacing: 1) {
                    Text(lead.customerName).font(.system(size: 18, weight: .heavy)).foregroundStyle(.white).lineLimit(1)
                    Text(lead.subject ?? "bm.lead.question".localized).font(.system(size: 15)).foregroundStyle(BusinessInk.onCard).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(BusinessText.ago(lead.lastMessageAt ?? lead.createdAt)).font(.system(size: 15)).foregroundStyle(BusinessInk.onCard)
            }
            if let question = lead.lastMessage ?? (lead.notes.isEmpty ? nil : lead.notes) {
                Text(question)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
            }
            BusinessPrimaryButton(title: "bm.home.answer".localized, trailingIcon: "arrow.right", height: 54) { store.openLeadID = lead.id }
                .padding(.top, 18)
                .accessibilityIdentifier("business.answer")
        }
        .padding(.horizontal, 18)
        .padding(.top, 30)
        .padding(.bottom, 18)
        .background(BusinessInk.card, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .festiveSnow(cornerRadius: 26)
    }

    @ViewBuilder private var weekNumbers: some View {
        if let week = store.week {
            VStack(alignment: .leading, spacing: 10) {
                BusinessSubtitle(text: "bm.home.week".localized)
                HStack(spacing: 0) {
                    BusinessNumber(value: week.views, label: "bm.stat.views")
                    BusinessNumber(value: week.totals["call"] ?? 0, label: "bm.stat.calls")
                    BusinessNumber(value: store.leadsThisWeek, label: "bm.stat.leads")
                }
            }
            .padding(.top, 28)
        }
    }
}

// MARK: - Pieces

private struct BusinessJoinQueue: ViewModifier {
    let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: Double = 0

    func body(content: Content) -> some View {
        content
            .modifier(BusinessWalk(progress: reduceMotion ? 1 : progress, stops: BusinessWalk.joinQueue))
            .onAppear { withAnimation(.linear(duration: 0.95).delay(delay)) { progress = 1 } }
    }
}

private struct BusinessNumber: View {
    let value: Int
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(value)")
                .font(.system(size: 32, weight: .black))
                .tracking(-1)
                .foregroundStyle(JourneyVisual.primaryText)
                .contentTransition(.numericText())
            Text(BusinessText.plural(label, value).trimmingCharacters(in: .whitespaces))
                .font(.system(size: 15))
                .foregroundStyle(JourneyVisual.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Sent, being looked at, open.
private struct BusinessReviewLine: View {
    let sentAt: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var runs = false

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            stop("bm.review.sent", note: BusinessText.ago(sentAt), state: 0)
            stop("bm.review.looking", note: "bm.review.day".localized, state: 1)
            stop("bm.review.open", note: "bm.review.write".localized, state: 2)
        }
        .background(alignment: .topLeading) {
            GeometryReader { geometry in
                let third = geometry.size.width / 3
                ZStack(alignment: .topLeading) {
                    Capsule().fill(JourneyVisual.lime).frame(width: third, height: 3)
                    Capsule()
                        .fill(JourneyVisual.softBorder)
                        .overlay(alignment: .leading) {
                            Capsule().fill(JourneyVisual.lime).frame(width: third * 0.4).offset(x: runs ? third : -third * 0.4)
                        }
                        .clipShape(Capsule())
                        .frame(width: third, height: 3)
                        .offset(x: third)
                }
                .offset(x: 14, y: 13)
            }
            .accessibilityHidden(true)
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: false)) { runs = true }
        }
    }

    private func stop(_ key: String, note: String, state: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Circle()
                .fill(state == 0 ? JourneyVisual.lime : JourneyVisual.pageBackground)
                .overlay(Circle().strokeBorder(state == 2 ? JourneyVisual.softBorder : JourneyVisual.lime, lineWidth: state == 1 ? 7 : 3))
                .overlay { if state == 0 { Image(systemName: "checkmark").font(.system(size: 13, weight: .black)).foregroundStyle(BusinessInk.ink) } }
                .frame(width: 29, height: 29)
            Text(key.localized)
                .font(.system(size: 16, weight: .heavy))
                .foregroundStyle(state == 2 ? JourneyVisual.secondaryText : JourneyVisual.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.top, 8)
            Text(note).font(.system(size: 14)).foregroundStyle(JourneyVisual.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct BusinessLeadRow: View {
    let lead: BusinessLead
    let index: Int
    let note: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                BusinessGuest(name: lead.customerName, index: index, size: 46, hatSize: 40, bobs: false)
                VStack(alignment: .leading, spacing: 1) {
                    Text(lead.customerName).font(.system(size: 17, weight: .heavy)).foregroundStyle(JourneyVisual.primaryText)
                    if !note.isEmpty { Text(note).font(.system(size: 15)).foregroundStyle(JourneyVisual.secondaryText) }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(BusinessText.ago(lead.lastMessageAt ?? lead.updatedAt)).font(.system(size: 15)).foregroundStyle(JourneyVisual.secondaryText)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(JourneyVisual.secondaryText)
            }
            .frame(minHeight: 78)
            .overlay(alignment: .bottom) { BusinessHairline() }
            .contentShape(Rectangle())
        }
        .buttonStyle(CardPressStyle())
        .accessibilityElement(children: .combine)
    }
}

struct BusinessBookingRow: View {
    let booking: BusinessBooking
    /// Outside of a day's list the date has to be said too.
    var showsDay = false
    /// A page that was pushed opens conversations on top of itself; otherwise the store does it.
    var openLead: ((String) -> Void)?
    @EnvironmentObject private var store: BusinessModeStore
    @EnvironmentObject private var appContainer: AppContainer
    @State private var editor: BusinessEditor?
    @State private var asksToWrite = false
    @State private var isWorking = false
    @State private var asksToCancel = false

    var body: some View {
        HStack(spacing: 14) {
            Menu { actions } label: { summary }
                .buttonStyle(.plain)
                .accessibilityIdentifier("business.booking.\(booking.id)")
            if booking.status == "requested" {
                Button {
                    isWorking = true
                    Task { await store.setStatus("confirmed", of: booking); isWorking = false }
                } label: {
                    Text("bm.booking.accept".localized)
                        .font(.system(size: 15, weight: .heavy))
                        .foregroundStyle(JourneyVisual.pageBackground)
                        .padding(.horizontal, 14)
                        .frame(height: 44)
                        .background(JourneyVisual.primaryText, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.94, hapticStyle: .medium))
                .disabled(isWorking)
            } else if booking.status == "no_show" {
                Text("bm.booking.missed".localized).font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.Colors.warning)
            } else {
                BusinessTick().businessPop()
            }
        }
        .frame(minHeight: 72)
        .overlay(alignment: .bottom) { BusinessHairline() }
        .confirmationDialog("\(booking.customerName), \(BusinessText.slot(booking.startsAt))", isPresented: $asksToCancel, titleVisibility: .visible) {
            Button("bm.booking.cancel".localized, role: .destructive) { set("cancelled") }
            Button("bm.booking.keep".localized, role: .cancel) {}
        }
        .confirmationDialog("bm.missed.title".localized(with: booking.customerName), isPresented: $asksToWrite, titleVisibility: .visible) {
            Button("bm.missed.write".localized) { writeAfterMissing() }
            Button("bm.missed.later".localized, role: .cancel) {}
        } message: { Text("bm.missed.text".localized) }
        .businessEditor($editor)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var actions: some View {
        if let id = booking.leadID, store.model.leads.contains(where: { $0.id == id }) {
            Button("bm.booking.write".localized, systemImage: "bubble.left") { open(id) }
        }
        if openLead == nil, let client = store.client(of: booking) {
            Button("bm.client.open".localized, systemImage: "person.crop.circle") { store.openClient = BusinessClientLink(id: client.id) }
        }
        let isOpen = ["requested", "confirmed"].contains(booking.status), hasStarted = booking.startsAt <= Date()
        if hasStarted && ["confirmed", "no_show"].contains(booking.status) {
            Button("bm.booking.done".localized, systemImage: "checkmark") { set("completed") }
        }
        if hasStarted && booking.status == "confirmed" {
            Button("bm.booking.no_show".localized, systemImage: "person.fill.xmark") { markMissing() }
        }
        if isOpen {
            Button("bm.booking.move".localized, systemImage: "calendar.badge.clock") { editor = .move(booking) }
            Button("bm.booking.cancel".localized, systemImage: "xmark", role: .destructive) { asksToCancel = true }
        }
    }

    private var summary: some View {
        HStack(spacing: 14) {
            Text(BusinessText.time(booking.startsAt))
                .font(.system(size: 23, weight: .black))
                .tracking(-0.6)
                .monospacedDigit()
                .foregroundStyle(JourneyVisual.primaryText)
                .frame(width: 74, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(showsDay ? "\(BusinessText.weekday(booking.startsAt)), \(BusinessText.dayAndMonth(booking.startsAt))" : booking.customerName).font(.system(size: 17, weight: .heavy)).foregroundStyle(JourneyVisual.primaryText)
                Text(details).font(.system(size: 15)).foregroundStyle(JourneyVisual.secondaryText)
            }
            .lineLimit(1)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 72)
        .contentShape(Rectangle())
    }

    private func set(_ status: String) { Task { await store.setStatus(status, of: booking) } }

    private var conversation: BusinessLead? { store.model.leads.first { $0.id == booking.leadID && $0.conversationID != nil } ?? store.client(of: booking).flatMap { store.lead(of: $0) } }

    private func markMissing() {
        Task {
            // Without a chat there is nowhere to write; the owner calls from the customer's card.
            if await store.setStatus("no_show", of: booking), conversation != nil { asksToWrite = true }
        }
    }

    /// A friendly question instead of silence. The owner reads it over and sends it.
    private func writeAfterMissing() {
        guard let lead = conversation else { return }
        let mine = KeychainStore.get("user_id")
        let theirs = lead.conversationID.flatMap { appContainer.chatStore.messages[$0] }?.last { $0.senderID != mine && !$0.words.isEmpty }?.words
        let language = BusinessReply.language(of: theirs, known: lead.customerLanguage)
        let first = lead.customerName.split(separator: " ").first.map(String.init) ?? lead.customerName
        store.prepared = (lead.id, BusinessReply.text("bm.say.missed", in: language, first, BusinessText.slot(booking.startsAt, language: language)))
        open(lead.id)
    }

    private func open(_ id: String) { if let openLead { openLead(id) } else { store.openLeadID = id } }

    private var details: String {
        let minutes = Int(booking.endsAt.timeIntervalSince(booking.startsAt) / 60)
        let service = booking.serviceTitle ?? store.model.services.first { $0.id == booking.serviceID }?.title
        return [service ?? "", BusinessText.duration(minutes)].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// The next holidays with one button that closes those days for booking; closed days get their snow.
struct BusinessHolidayCard: View {
    @EnvironmentObject private var store: BusinessModeStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true

    struct Day: Identifiable {
        let date: Date
        let name: String
        var id: Date { date }
    }

    /// Holidays within the next month that nobody has decided about yet, or that are already closed.
    static func upcoming(country: ResidenceCountry, region: String?, now: Date = Date()) -> [Day] {
        let language = AppLanguage.current
        var days = HolidayCatalog.holidays(country: country, region: region, from: now)
            .filter { $0.kind == .public && $0.day < now.addingTimeInterval(31 * 86_400) }
            .map { Day(date: localDay($0.date) ?? $0.day, name: $0.displayName(languageCode: language.rawValue)) }
        // Christmas Eve is no public holiday, but it is the day people ask about.
        let calendar = Calendar.current, parts = calendar.dateComponents([.year, .month, .day], from: now)
        if parts.month == 12, (parts.day ?? 0) <= 24, let eve = calendar.date(from: DateComponents(year: parts.year, month: 12, day: 24)),
           !days.contains(where: { calendar.isDate($0.date, inSameDayAs: eve) }) {
            days.append(Day(date: eve, name: "bm.holiday.eve".localized))
        }
        return Array(days.sorted { $0.date < $1.date }.prefix(3))
    }

    /// "2026-12-25" as that day on this phone. The catalogue's dates start at midnight in Zurich,
    /// which is still the day before on a phone further west.
    private static func localDay(_ text: String) -> Date? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    private var days: [Day] {
        let country = ResidenceCountry(rawValue: store.profile?.countryCode ?? APIClient.countryCode) ?? .switzerland
        return Self.upcoming(country: country, region: store.profile?.subdivisionCode ?? store.profile?.canton)
    }

    private var isClosed: Bool { days.allSatisfy { store.isClosed($0.date) } }

    var body: some View {
        // Without the server's list of closed days the button would promise something that does not happen.
        if store.closedDays != nil && !days.isEmpty && store.hasHours {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text((isChristmas ? "bm.holiday.christmas" : "bm.holiday.soon").localized).font(.system(size: 22, weight: .black)).foregroundStyle(.white)
                    Spacer()
                    if festiveDecor && FestiveSeason.isSeasonNow { BusinessSnowflake() }
                }
                .padding(.horizontal, 2)
                HStack(spacing: 8) {
                    ForEach(Array(days.enumerated()), id: \.element.id) { index, day in tile(day, index: index) }
                }
                .padding(.top, 16)
                if isClosed {
                    HStack(spacing: 10) {
                        BusinessTick()
                        Text("bm.holiday.closed".localized).font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
                        Spacer()
                        Button("bm.holiday.undo".localized) { Task { await store.setDays(days.map(\.date), closed: false) } }
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(BusinessInk.onCard)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .frame(height: 54)
                    .padding(.top, 12)
                    .padding(.horizontal, 6)
                } else {
                    BusinessPrimaryButton(title: "bm.holiday.close".localized, height: 54) {
                        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                        Task { await store.setDays(days.map(\.date), closed: true) }
                    }
                    .padding(.top, 12)
                    .accessibilityIdentifier("business.holiday.close")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .padding(.bottom, 16)
            .background(BusinessInk.card, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
    }

    private var isChristmas: Bool { days.contains { Calendar.current.component(.month, from: $0.date) == 12 } }

    private func tile(_ day: Day, index: Int) -> some View {
        let isShut = store.isClosed(day.date)
        return VStack(spacing: 1) {
            Text(BusinessText.shortWeekday(day.date)).font(.system(size: 13)).opacity(0.75)
            Text(BusinessText.dayNumber(day.date)).font(.system(size: 30, weight: .black)).tracking(-0.9)
            Text(day.name)
                .font(.system(size: 13, weight: .bold))
                .multilineTextAlignment(.center)
                .lineLimit(2, reservesSpace: days.contains { $0.name.count > 13 })
                .minimumScaleFactor(0.8)
                .padding(.top, 2)
        }
        .foregroundStyle(isShut ? BusinessInk.ink : .white)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .frame(height: days.contains { $0.name.count > 13 } ? 110 : 96)
        .background(isShut ? Color(red: 0.918, green: 0.949, blue: 0.969) : Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(alignment: .top) {
            if isShut && festiveDecor && FestiveSeason.isSeasonNow {
                FestiveSnowDrift(cornerRadius: 18)
                    .fill(.white)
                    .frame(height: 18)
                    .offset(y: -2)
                    .transition(.asymmetric(insertion: .offset(y: -34).combined(with: .opacity), removal: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.7).delay(Double(index) * 0.12), value: isShut)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(BusinessText.dayAndMonth(day.date)), \(day.name)\(isShut ? ", \("bm.holiday.day_closed".localized)" : "")")
    }
}

private struct BusinessSnowflake: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turns = false

    var body: some View {
        Image(systemName: "snowflake")
            .font(.system(size: 22, weight: .semibold))
            .foregroundStyle(JourneyVisual.lime)
            .rotationEffect(.degrees(turns ? 360 : 0))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.linear(duration: 14).repeatForever(autoreverses: false)) { turns = true }
            }
            .accessibilityHidden(true)
    }
}
