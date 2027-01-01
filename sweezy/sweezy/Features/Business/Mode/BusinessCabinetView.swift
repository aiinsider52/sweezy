import SwiftUI

/// Lists behind the cabinet rows.
enum BusinessCabinetPage: String, Hashable, Identifiable {
    case services, clients, reviews, replies, documents, receptionist, team, offers, promotion, club
    var id: String { rawValue }
}

/// The switch back, the shop's card, and everything that is set up once.
struct BusinessCabinetView: View {
    @EnvironmentObject private var store: BusinessModeStore
    @Environment(\.businessScale) private var scale
    @State private var editor: BusinessEditor?
    @State private var opened: BusinessCabinetPage?

    var body: some View {
        BusinessPage {
            BusinessModeSwitch(isBusiness: true).padding(.top, 14).businessRise()
            shopCard.padding(.top, 24).businessRise(1)
            VStack(spacing: 0) {
                row(.services, "tag", JourneyCategoryPalette.lime, count(store.model.services.count, of: store.growth.plan?.limits.services))
                row(.clients, "person.2", JourneyCategoryPalette.sky, "\(store.model.clients.count)")
                row(.reviews, "star", JourneyCategoryPalette.sand, reviews)
                row(.replies, "text.bubble", JourneyCategoryPalette.coral, count(store.model.quickReplies.count, of: store.growth.plan?.limits.quickReplies))
                if store.profile?.businessKind == .club { row(.club, "person.3", JourneyCategoryPalette.lilac, "\(store.growth.clubMembers.count)") }
                if shows(.pro) { row(.documents, "doc.text", JourneyCategoryPalette.graphite, store.growth.tier >= .pro ? "\(store.model.documents.count)" : BusinessPlanTier.pro.title) }
                if shows(.business) { row(.receptionist, "sparkles", JourneyCategoryPalette.graphite, store.growth.tier >= .business ? receptionistValue : BusinessPlanTier.business.title) }
                if shows(.business) { row(.team, "person.badge.plus", JourneyCategoryPalette.graphite, store.growth.tier >= .business ? "\(store.model.team.count)" : BusinessPlanTier.business.title) }
            }
            .padding(.top, 8)
            .businessRise(2)
            if Sales.isOpen { planRow }
        }
        .businessEditor($editor)
        .navigationDestination(item: $opened) { BusinessListPage(page: $0) }
        .onChange(of: store.openPage, initial: true) { _, page in
            guard let page else { return }
            opened = page
            store.openPage = nil
        }
    }

    /// What needs a bigger plan is only listed when there is a way to get one.
    private func shows(_ tier: BusinessPlanTier) -> Bool { Sales.isOpen || store.growth.tier >= tier }

    private var planRow: some View {
        Button { editor = .plans } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("bm.cabinet.plan".localized(with: store.growth.tier.title)).font(.system(size: 17, weight: .heavy)).foregroundStyle(JourneyVisual.primaryText)
                    Text("bm.cabinet.compare".localized).font(.system(size: 15)).foregroundStyle(JourneyVisual.secondaryText)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .bold)).foregroundStyle(JourneyVisual.secondaryText)
            }
            .padding(18)
            .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(CardPressStyle())
        .padding(.top, 20)
        .businessRise(3)
    }

    private var shopCard: some View {
        ZStack(alignment: .bottom) {
            BusinessShopScene(
                name: store.name, category: store.category, address: store.profile?.address,
                lights: store.stage == .approved ? .lit : BusinessShopLights(sign: true, garland: store.preparedSteps),
                height: 160 * scale, shopWidth: 210 * scale
            )
            .frame(maxHeight: .infinity, alignment: .top)
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(store.name).font(.system(size: 18, weight: .black)).foregroundStyle(.white).lineLimit(1)
                    Text(status).font(.system(size: 14)).foregroundStyle(BusinessInk.onCard).lineLimit(1)
                }
                Spacer()
                Button { editor = .profile } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(BusinessInk.ink)
                        .frame(width: 44, height: 44)
                        .background(JourneyVisual.lime, in: Circle())
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.92, hapticStyle: .light))
                .accessibilityLabel("business.growth.edit_page".localized)
            }
            .padding(.leading, 18)
            .padding(.trailing, 12)
            .padding(.bottom, 10)
        }
        .frame(height: 220 * scale)
        .background(BusinessInk.night)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .festiveSnow(cornerRadius: 28)
    }

    private var status: String {
        switch store.stage {
        case .approved: return Sales.isOpen ? "bm.cabinet.published".localized(with: store.growth.tier.title) : "business.status.approved".localized
        case .rejected: return "bm.status.rejected".localized
        case .suspended: return "bm.status.suspended".localized
        default: return "bm.status.review".localized
        }
    }

    /// Automatic answers of this month, "12 of 300".
    private var receptionistValue: String {
        guard let replies = store.growth.plan?.receptionistReplies else { return "" }
        return "bm.cabinet.of".localized(with: "\(replies.used)", "\(replies.limit)")
    }

    private var reviews: String {
        guard let rating = store.profile?.averageRating, let count = store.profile?.reviewCount, count > 0 else { return "bm.cabinet.no_reviews".localized }
        return "\(rating.formatted(.number.precision(.fractionLength(1)).locale(AppLanguage.current.locale))) (\(count))"
    }

    private func count(_ used: Int, of limit: Int?) -> String {
        guard let limit, limit > 0, limit < 100 else { return "\(used)" }
        return "bm.cabinet.of".localized(with: "\(used)", "\(limit)")
    }

    private func row(_ page: BusinessCabinetPage, _ icon: String, _ swatch: JourneyCategorySwatch, _ value: String) -> some View {
        BusinessRow(icon: icon, swatch: swatch, title: "bm.cabinet.\(page.rawValue)".localized, value: value) { opened = page }
            .accessibilityIdentifier("business.cabinet.\(page.rawValue)")
    }
}

/// One list: what is there, a plus, and an honest word when it needs another plan.
struct BusinessListPage: View {
    let page: BusinessCabinetPage
    @EnvironmentObject private var store: BusinessModeStore
    @Environment(\.dismiss) private var dismiss
    @State private var editor: BusinessEditor?
    @State private var card: BusinessClientLink?
    @State private var deleting: (id: String, title: String)?
    @State private var showsPublicPage = false

    private var requiredTier: BusinessPlanTier {
        switch page {
        case .documents, .offers: return .pro
        case .receptionist, .team: return .business
        default: return .free
        }
    }

    private var addForm: BusinessEditor? {
        switch page {
        case .services: return .service()
        case .clients: return .client()
        case .replies: return .quickReply
        case .documents: return .document
        case .team: return .team
        default: return nil
        }
    }

    private var isLocked: Bool { store.growth.tier < requiredTier }

    private var isEmpty: Bool {
        switch page {
        case .services: return store.model.services.isEmpty
        case .clients: return store.model.clients.isEmpty
        case .replies: return store.model.quickReplies.isEmpty
        case .documents: return store.model.documents.isEmpty
        case .team: return store.model.team.isEmpty
        default: return false
        }
    }

    private var pose: SweezyCompanionPose {
        // Only the poses drawn head to toe: the others end at the waist and would float on an empty page.
        switch page {
        case .clients, .team, .reviews, .club: return .people
        case .documents, .receptionist: return .help
        case .services, .replies, .offers, .promotion: return .plan
        }
    }

    private var companion: some View {
        SweezyCompanionPicture(pose: pose).frame(height: 290).frame(maxWidth: .infinity).padding(.top, 40).businessRise(2).accessibilityHidden(true)
    }

    @ViewBuilder var body: some View {
        // The receptionist is a form of its own, with its own header and button.
        if page == .receptionist && !isLocked {
            AIReceptionistSettingsView(model: store.model).interactiveSwipeBackEnabled()
        } else {
            listPage
        }
    }

    private var listPage: some View {
        BusinessPage {
            HStack(spacing: 12) {
                BusinessRoundButton(icon: "arrow.left", label: "common.back".localized) { dismiss() }
                Spacer()
                if let addForm, !isLocked, !isEmpty { BusinessRoundButton(icon: "plus", label: "bm.list.add".localized, isFilled: true) { editor = addForm } }
            }
            .padding(.top, 8)
            BusinessTitle(text: "bm.cabinet.\(page.rawValue)".localized, size: 34).padding(.top, 18).businessRise()
            Group {
                if isLocked { locked } else { list }
            }
            .padding(.top, 14)
            .businessRise(1)
        }
        .toolbar(.hidden, for: .navigationBar)
        .interactiveSwipeBackEnabled()
        .businessEditor($editor)
        .navigationDestination(item: $card) { BusinessClientCard(clientID: $0.id) }
        .fullScreenCover(isPresented: $showsPublicPage) { BusinessClientPage() }
        .confirmationDialog(deleting?.title ?? "", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("common.delete".localized, role: .destructive) { if let id = deleting?.id { remove(id) } }
            Button("common.cancel".localized, role: .cancel) {}
        }
    }

    private var locked: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("bm.list.locked.\(page.rawValue)".localized).font(.system(size: 17)).foregroundStyle(JourneyVisual.secondaryText).fixedSize(horizontal: false, vertical: true)
            BusinessPrimaryButton(title: "bm.list.plan".localized(with: requiredTier.title), trailingIcon: "arrow.right") { editor = .plans }
            companion
        }
    }

    @ViewBuilder private var list: some View {
        switch page {
        case .services:
            rows(store.model.services, id: \.id, open: { editor = .service($0) }) { item in
                (item.title, [BusinessText.duration(item.durationMinutes), BusinessText.price(item)].filter { !$0.isEmpty }.joined(separator: ", "))
            }
        case .clients:
            rows(store.model.clients, id: \.id, canDelete: false, openIcon: "chevron.right", open: { card = BusinessClientLink(id: $0.id) }) { item in
                (item.displayName, item.bookingCount > 0 ? BusinessText.plural("bm.clients.bookings", item.bookingCount) : (item.phone ?? item.email ?? ""))
            }
        case .replies: rows(store.model.quickReplies, id: \.id) { ($0.title, BusinessReplyTemplate.shown($0.body)) }
        case .documents: rows(store.model.documents, id: \.id, canDelete: false) { ("\($0.title)", "\($0.number), \(String(format: "%.2f", Double($0.totalCents) / 100)) \($0.currency)") }
        case .team: rows(store.model.team, id: \.id) { ($0.displayName, $0.email) }
        case .reviews: if let profile = store.profile { BusinessReviewsPanel(growth: store.growth, profile: profile) }
        case .receptionist: EmptyView()
        case .offers: BusinessOffersPanel(growth: store.growth, profile: store.profile) { editor = .plans }
        case .club: BusinessClubPanel(growth: store.growth)
        case .promotion:
            if let profile = store.profile {
                BusinessPromotionPanel(growth: store.growth, profile: profile, openPublicPage: { showsPublicPage = true }, openPlans: { editor = .plans }, editProfile: { editor = .profile })
            }
        }
    }

    @ViewBuilder private func rows<Item>(_ items: [Item], id: KeyPath<Item, String>, canDelete: Bool = true, openIcon: String = "pencil", open: ((Item) -> Void)? = nil, text: @escaping (Item) -> (title: String, note: String)) -> some View {
        if items.isEmpty {
            VStack(alignment: .leading, spacing: 20) {
                Text("bm.list.empty.\(page.rawValue)".localized).font(.system(size: 17)).foregroundStyle(JourneyVisual.secondaryText).fixedSize(horizontal: false, vertical: true)
                if let addForm { BusinessPrimaryButton(title: "bm.list.add".localized, icon: "plus") { editor = addForm } }
                companion
            }
        } else {
            VStack(spacing: 0) {
                ForEach(items, id: id) { item in
                    let words = text(item)
                    let number = items.firstIndex { $0[keyPath: id] == item[keyPath: id] } ?? 0
                    HStack(spacing: 12) {
                        Button { open?(item) } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(words.title).font(.system(size: 17, weight: .heavy)).foregroundStyle(JourneyVisual.primaryText)
                                    if !words.note.isEmpty { Text(words.note).font(.system(size: 15)).foregroundStyle(JourneyVisual.secondaryText).lineLimit(2) }
                                }
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                if open != nil { Image(systemName: openIcon).font(.system(size: 16, weight: .semibold)).foregroundStyle(JourneyVisual.secondaryText) }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .allowsHitTesting(open != nil)
                        .accessibilityRemoveTraits(open == nil ? .isButton : [])
                        .accessibilityIdentifier("business.list.row.\(number)")
                        if canDelete {
                            Button { deleting = (item[keyPath: id], words.title) } label: {
                                Image(systemName: "trash").font(.system(size: 16, weight: .semibold)).foregroundStyle(JourneyVisual.secondaryText).frame(width: 44, height: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("common.delete".localized)
                        }
                    }
                    .padding(.vertical, 10)
                    .frame(minHeight: 66)
                    .overlay(alignment: .bottom) { BusinessHairline() }
                }
            }
        }
    }

    private func remove(_ id: String) {
        Task {
            do {
                switch page {
                case .services: try await BusinessProAPI.deleteService(id: id)
                case .replies: try await BusinessProAPI.deleteQuickReply(id: id)
                case .team: try await BusinessProAPI.removeTeamMember(id: id)
                default: return
                }
                await store.load()
            } catch {
                store.notice = error.localizedDescription
            }
        }
    }
}
