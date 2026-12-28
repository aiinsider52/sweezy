import Charts
import SwiftUI

@MainActor
final class BusinessGrowthModel: ObservableObject {
    @Published var plan: BusinessPlanInfo?
    @Published var stats: BusinessStats?
    @Published var offers: [BusinessOffer] = []
    @Published var reviews: [BusinessReview] = []
    @Published var clubMembers: [BusinessClubMember] = []
    @Published var myClubs: [BusinessClubMember] = []
    @Published var statsDays = 30
    @Published var error: String?

    var tier: BusinessPlanTier { plan?.tier ?? .free }

    func load(isClub: Bool) async {
        async let planTask = BusinessProAPI.plan()
        async let statsTask = BusinessProAPI.stats(days: statsDays)
        async let offersTask = BusinessProAPI.offers()
        async let reviewsTask = BusinessProAPI.myReviews()
        async let clubsTask = BusinessProAPI.myClubs()
        plan = try? await planTask
        stats = try? await statsTask
        offers = (try? await offersTask) ?? offers
        reviews = (try? await reviewsTask) ?? reviews
        myClubs = (try? await clubsTask) ?? myClubs
        if isClub { clubMembers = (try? await BusinessProAPI.clubMembers()) ?? clubMembers }
    }

    func reloadStats() async {
        stats = try? await BusinessProAPI.stats(days: statsDays)
    }

    func saveOffer(_ payload: BusinessOfferPayload, editing: BusinessOffer?) async -> Bool {
        do {
            if let editing {
                let updated = try await BusinessProAPI.updateOffer(id: editing.id, payload: payload)
                if let index = offers.firstIndex(where: { $0.id == editing.id }) { offers[index] = updated }
            } else {
                offers.insert(try await BusinessProAPI.createOffer(payload), at: 0)
            }
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func toggle(_ offer: BusinessOffer) async {
        let payload = BusinessOfferPayload(title: offer.title, description: offer.description, discountLabel: offer.discountLabel, promoCode: offer.promoCode, endsAt: offer.endsAt, isActive: !offer.isActive)
        _ = await saveOffer(payload, editing: offer)
    }

    func delete(_ offer: BusinessOffer) async {
        do {
            try await BusinessProAPI.deleteOffer(id: offer.id)
            offers.removeAll { $0.id == offer.id }
        } catch { self.error = error.localizedDescription }
    }

    func reply(to review: BusinessReview, text: String) async -> Bool {
        do {
            let updated = try await BusinessProAPI.replyToReview(id: review.id, text: text)
            if let index = reviews.firstIndex(where: { $0.id == review.id }) { reviews[index] = updated }
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func decide(_ member: BusinessClubMember, approve: Bool) async {
        do {
            let updated = try await BusinessProAPI.reviewClubMember(id: member.id, approve: approve)
            if let index = clubMembers.firstIndex(where: { $0.id == member.id }) { clubMembers[index] = updated }
        } catch { self.error = error.localizedDescription }
    }
}

// MARK: - Promotion tab

struct BusinessPromotionPanel: View {
    @ObservedObject var growth: BusinessGrowthModel
    @ObservedObject var store = BusinessStoreManager.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    let profile: BusinessProfile
    let openPublicPage: () -> Void
    let openPlans: () -> Void
    let editProfile: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            pageStatusCard
            statsCard
            if Sales.isOpen {
                BusinessBoostCard(growth: growth, store: store, isApproved: profile.status == "approved", editProfile: editProfile)
                planCard
            }
        }
        .task { if Sales.isOpen { await store.load() } }
    }

    private var pageStatusCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                BusinessAvatar(logoURL: profile.logoURL, name: profile.displayName, category: BusinessCategory(rawValue: profile.category) ?? .other, size: 52)
                VStack(alignment: .leading, spacing: 4) {
                    Text(profile.displayName).font(.system(size: 17, weight: .bold)).foregroundStyle(JourneyVisual.primaryText)
                    Label(statusText, systemImage: statusIcon)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(profile.status == "approved" ? JourneyVisual.accentText : .orange)
                }
                Spacer()
            }
            if profile.status == "rejected", let reason = profile.rejectionReason {
                Text(reason).font(.system(size: 13)).foregroundStyle(.orange)
            }
            HStack(spacing: 8) {
                Button(action: openPublicPage) {
                    Label("business.growth.open_page".localized, systemImage: "eye.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(JourneyVisual.lime, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(profile.status != "approved")
                .opacity(profile.status == "approved" ? 1 : 0.5)
                Button(action: editProfile) {
                    Label("business.growth.edit_page".localized, systemImage: "pencil")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(JourneyVisual.primaryText)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(JourneyVisual.softSurface, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .businessCard()
    }

    private var statusText: String {
        switch profile.status {
        case "approved": return "business.status.approved".localized
        case "pending": return "business.status.pending".localized
        case "rejected": return "business.status.rejected".localized
        case "suspended": return "business.status.suspended".localized
        default: return "business.status.draft".localized
        }
    }

    private var statusIcon: String {
        switch profile.status {
        case "approved": return "checkmark.seal.fill"
        case "pending": return "hourglass"
        default: return "exclamationmark.triangle.fill"
        }
    }

    private var statsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("business.growth.stats".localized).font(.system(size: 18, weight: .bold)).foregroundStyle(JourneyVisual.primaryText)
                Spacer()
                Menu {
                    ForEach([7, 30, 90, 365].filter { $0 <= max(Sales.isOpen ? 90 : 7, growth.stats?.maxDays ?? 0) }, id: \.self) { days in
                        Button("business.growth.days".localized(with: days)) {
                            growth.statsDays = days
                            Task { await growth.reloadStats() }
                        }
                    }
                } label: {
                    Label("business.growth.days".localized(with: growth.stats?.days ?? growth.statsDays), systemImage: "calendar")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(JourneyVisual.primaryText)
                        .padding(.horizontal, 10)
                        .frame(height: 32)
                        .background(JourneyVisual.softSurface, in: Capsule())
                }
            }
            HStack(spacing: 10) {
                statTile("business.growth.views".localized, growth.stats?.views ?? 0, "eye.fill", JourneyCategoryPalette.sky)
                statTile("business.growth.actions".localized, growth.stats?.actions ?? 0, "hand.tap.fill", JourneyCategoryPalette.lime)
            }
            if let series = growth.stats?.series, series.contains(where: { $0.views + $0.actions > 0 }) {
                Chart(series) { day in
                    BarMark(x: .value("day", day.date, unit: .day), y: .value("views", day.views))
                        .foregroundStyle(JourneyCategoryPalette.sky.ink.opacity(0.75))
                    LineMark(x: .value("day", day.date, unit: .day), y: .value("actions", day.actions))
                        .foregroundStyle(JourneyVisual.accentStrong)
                        .interpolationMethod(.catmullRom)
                }
                .chartYAxis { AxisMarks(position: .leading) }
                .frame(height: 150)
                .accessibilityLabel("business.growth.chart".localized)
            } else {
                Text("business.growth.no_stats".localized)
                    .font(.system(size: 13))
                    .foregroundStyle(JourneyVisual.secondaryText)
            }
            if let totals = growth.stats?.totals {
                HStack(spacing: 6) {
                    ForEach([("call", "phone.fill"), ("route", "map.fill"), ("website", "safari.fill"), ("booking", "calendar"), ("offer", "tag.fill")], id: \.0) { key, icon in
                        VStack(spacing: 3) {
                            Image(systemName: icon).font(.system(size: 12, weight: .bold)).foregroundStyle(JourneyVisual.accentText)
                            Text("\(totals[key] ?? 0)").font(.system(size: 14, weight: .black)).foregroundStyle(JourneyVisual.primaryText)
                            Text("business.metric.\(key)".localized).font(.system(size: 9, weight: .semibold)).foregroundStyle(JourneyVisual.secondaryText).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            if Sales.isOpen, let stats = growth.stats, stats.maxDays < 90 {
                Button(action: openPlans) {
                    Label("business.growth.stats_locked".localized(with: stats.maxDays), systemImage: "lock.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(JourneyVisual.accentText)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .businessCard()
    }

    private func statTile(_ title: String, _ value: Int, _ icon: String, _ swatch: JourneyCategorySwatch) -> some View {
        HStack(spacing: 10) {
            JourneyCategoryIcon(symbol: icon, swatch: swatch, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(value)").font(.system(size: 22, weight: .black)).foregroundStyle(JourneyVisual.primaryText)
                    .contentTransition(.numericText(value: Double(value)))
                Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(JourneyVisual.secondaryText)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var planCard: some View {
        Button(action: openPlans) {
            HStack(spacing: 12) {
                if !typeSize.isAccessibilitySize { JourneyCategoryIcon(symbol: "crown.fill", swatch: JourneyCategoryPalette.sand, size: 44) }
                VStack(alignment: .leading, spacing: 3) {
                    Text("business.plan.current".localized(with: growth.tier.title)).planFont(17, .bold).foregroundStyle(JourneyVisual.primaryText)
                    Text(planSubtitle).planFont(15).foregroundStyle(JourneyVisual.secondaryText)
                    if let replies = growth.plan?.receptionistReplies {
                        Text("business.plan.ai_replies".localized(with: "\(replies.used)", "\(replies.limit)")).planFont(15).foregroundStyle(JourneyVisual.secondaryText)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(JourneyVisual.secondaryText)
            }
            .padding(16)
            .businessCard()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("business.promotion.plan")
    }

    private var planSubtitle: String {
        BusinessPlanStatus.line(growth.plan, renewal: store.shelf.renewal, nextItem: store.nextItem) ?? "business.plan.upgrade_hint".localized
    }
}

// MARK: - Offers tab

struct BusinessOffersPanel: View {
    @ObservedObject var growth: BusinessGrowthModel
    let profile: BusinessProfile?
    let openPlans: () -> Void
    @State private var editing: BusinessOffer?
    @State private var creating = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("business.offers.manage_title".localized).font(.system(size: 26, weight: .black)).foregroundStyle(JourneyVisual.primaryText)
                    Text("business.offers.manage_subtitle".localized).font(.system(size: 14)).foregroundStyle(JourneyVisual.secondaryText)
                }
                Spacer()
                if growth.tier >= .pro {
                    Button { creating = true } label: {
                        Image(systemName: "plus").font(.headline).foregroundStyle(.black).frame(width: 40, height: 40).background(JourneyVisual.lime, in: Circle())
                    }
                    .accessibilityLabel("business.offers.add".localized)
                }
            }
            if growth.tier < .pro {
                lockedCard
            } else if growth.offers.isEmpty {
                MascotEmptyState(title: "business.offers.empty_title".localized, subtitle: "business.offers.empty_subtitle".localized, actionTitle: "business.offers.add".localized, spot: .noOffers, action: { creating = true })
            }
            ForEach(growth.offers) { offer in
                VStack(alignment: .leading, spacing: 10) {
                    BusinessOfferTicket(offer: offer)
                        .opacity(offer.isActive ? 1 : 0.5)
                    HStack {
                        Toggle("business.offers.active".localized, isOn: Binding(get: { offer.isActive }, set: { _ in Task { await growth.toggle(offer) } }))
                            .tint(JourneyVisual.lime)
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Button("common.edit".localized) { editing = offer }.font(.system(size: 13, weight: .bold))
                        Button(role: .destructive) { Task { await growth.delete(offer) } } label: { Image(systemName: "trash") }
                            .accessibilityLabel("common.delete".localized)
                    }
                    .foregroundStyle(JourneyVisual.primaryText)
                }
            }
        }
        .sheet(isPresented: $creating) { BusinessOfferEditor(growth: growth, editing: nil, profile: profile) }
        .sheet(item: $editing) { BusinessOfferEditor(growth: growth, editing: $0, profile: profile) }
    }

    private var lockedCard: some View {
        Button(action: openPlans) {
            HStack(spacing: 12) {
                Image(systemName: "lock.fill").font(.title3).foregroundStyle(JourneyVisual.accentText)
                VStack(alignment: .leading, spacing: 3) {
                    Text("business.offers.locked_title".localized).font(.system(size: 15, weight: .bold)).foregroundStyle(JourneyVisual.primaryText)
                    Text("business.offers.locked_subtitle".localized).font(.system(size: 12)).foregroundStyle(JourneyVisual.secondaryText).multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "arrow.right").foregroundStyle(JourneyVisual.primaryText)
            }
            .padding(16)
            .businessCard(stroke: JourneyVisual.lime.opacity(0.5))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Reviews tab

struct BusinessReviewsPanel: View {
    @ObservedObject var growth: BusinessGrowthModel
    let profile: BusinessProfile
    @State private var replying: BusinessReview?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("business.page.reviews".localized).font(.system(size: 26, weight: .black)).foregroundStyle(JourneyVisual.primaryText)
                BusinessRatingLabel(rating: profile.averageRating, count: profile.reviewCount ?? 0)
            }
            Text("business.reviews.owner_hint".localized).font(.system(size: 13)).foregroundStyle(JourneyVisual.secondaryText)
            if growth.reviews.isEmpty {
                MascotEmptyState(title: "business.reviews.owner_empty_title".localized, subtitle: "business.reviews.owner_empty_subtitle".localized, spot: .noReviews)
            }
            ForEach(growth.reviews) { review in
                VStack(alignment: .leading, spacing: 8) {
                    BusinessReviewRow(review: review)
                    if review.ownerReply == nil {
                        Button("business.reviews.reply".localized) { replying = review }
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(JourneyVisual.accentText)
                    }
                }
            }
        }
        .sheet(item: $replying) { BusinessReviewReplyEditor(growth: growth, review: $0) }
    }
}

// MARK: - Club tab

struct BusinessClubPanel: View {
    @ObservedObject var growth: BusinessGrowthModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("business.club.manage_title".localized).font(.system(size: 26, weight: .black)).foregroundStyle(JourneyVisual.primaryText)
                Text("business.club.manage_subtitle".localized).font(.system(size: 14)).foregroundStyle(JourneyVisual.secondaryText)
            }
            let pending = growth.clubMembers.filter { $0.status == "pending" }
            let approved = growth.clubMembers.filter { $0.status == "approved" }
            if !pending.isEmpty {
                BusinessSectionHeader(title: "business.club.requests".localized, trailing: "\(pending.count)")
                ForEach(pending) { member in
                    VStack(alignment: .leading, spacing: 10) {
                        BusinessDirectoryCard(business: member.business) {}
                            .allowsHitTesting(false)
                        HStack {
                            Button("business.club.approve".localized) { Task { await growth.decide(member, approve: true) } }
                                .font(.system(size: 13, weight: .bold)).foregroundStyle(.black)
                                .padding(.horizontal, 16).frame(height: 38).background(JourneyVisual.lime, in: Capsule())
                            Button("business.club.reject".localized) { Task { await growth.decide(member, approve: false) } }
                                .font(.system(size: 13, weight: .bold)).foregroundStyle(JourneyVisual.primaryText)
                                .padding(.horizontal, 16).frame(height: 38).background(JourneyVisual.softSurface, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            BusinessSectionHeader(title: "business.page.members".localized, trailing: "\(approved.count)")
            if approved.isEmpty {
                MascotEmptyState(title: "business.club.empty_title".localized, subtitle: "business.club.empty_subtitle".localized, spot: .club)
            }
            ForEach(approved) { member in
                BusinessDirectoryCard(business: member.business) {}
                    .allowsHitTesting(false)
            }
        }
    }
}

struct BusinessMyClubsCard: View {
    let memberships: [BusinessClubMember]

    var body: some View {
        if !memberships.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("business.page.clubs".localized).font(.system(size: 17, weight: .bold)).foregroundStyle(JourneyVisual.primaryText)
                ForEach(memberships) { membership in
                    HStack(spacing: 10) {
                        BusinessAvatar(logoURL: membership.business.logoURL, name: membership.business.displayName, category: .community, size: 34)
                        Text(membership.business.displayName).font(.system(size: 14, weight: .bold)).foregroundStyle(JourneyVisual.primaryText)
                        Spacer()
                        BusinessPill(title: "business.club.status.\(membership.status)".localized, highlighted: membership.status == "approved")
                    }
                }
            }
            .padding(16)
            .businessCard()
        }
    }
}
