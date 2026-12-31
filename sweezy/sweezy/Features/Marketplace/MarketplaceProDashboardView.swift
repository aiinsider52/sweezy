import SwiftUI

struct MarketplaceProDashboardView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appContainer: AppContainer
    @EnvironmentObject private var lockManager: AppLockManager
    @EnvironmentObject private var sessionManager: SessionManager
    let dashboard: MarketplaceProDashboard?
    let listings: [ServiceListing]
    let workspace: BusinessWorkspace?
    let onPromoted: (ServiceListing) -> Void
    @StateObject private var model: BusinessProViewModel
    @StateObject private var growth = BusinessGrowthModel()
    @State private var tab: ProTab = .today
    @State private var showPlans = false
    @State private var publicPage: BusinessPageTarget?
    @State private var editor: ProSheet?
    @State private var selectedConversation: ChatConversation?
    @State private var showPlusPaywall = false

    init(
        dashboard: MarketplaceProDashboard?,
        listings: [ServiceListing],
        workspace: BusinessWorkspace? = nil,
        onPromoted: @escaping (ServiceListing) -> Void
    ) {
        self.dashboard = dashboard
        self.listings = listings
        self.workspace = workspace
        self.onPromoted = onPromoted
        _model = StateObject(wrappedValue: BusinessProViewModel(workspace: workspace))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                JourneyPageBackground()
                if model.isLoading && model.profile == nil {
                    ProgressView().tint(JourneyVisual.lime)
                } else if model.profile == nil {
                    BusinessOnboardingFlow(model: model) { tab = .growth }
                } else {
                    mainContent
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { Image(systemName: "xmark") } }
                ToolbarItem(placement: .primaryAction) { Button { Task { await model.load() } } label: { Image(systemName: "arrow.clockwise") }.disabled(model.isLoading) }
            }
            .navigationBarTitleDisplayMode(.inline)
            .alert("Sweezy Pro", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
                Button("OK") { model.error = nil }
            } message: { Text(model.error ?? "") }
            .sheet(item: $editor) { sheet in
                switch sheet {
                case .profile:
                    NavigationStack {
                        BusinessOnboardingFlow(model: model, startsAtIntro: false) { editor = nil }
                            .navigationTitle("business.growth.edit_page".localized)
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("common.close".localized) { editor = nil } } }
                    }
                case .service: BusinessServiceEditor(model: model, growth: growth, listings: listings)
                case .booking: BusinessBookingEditor(model: model, bookings: model.bookings, day: nil)
                case .client: BusinessClientEditor(model: model)
                case .quickReply: BusinessQuickReplyEditor(model: model, growth: growth)
                case .team: BusinessTeamEditor(model: model, growth: growth)
                case .availability: BusinessAvailabilityEditor(model: model)
                case .document: BusinessDocumentEditor(model: model)
                }
            }
            .fullScreenCover(item: $selectedConversation) { ChatConversationView(conversation: $0).environmentObject(appContainer) }
            .sheet(isPresented: $showPlans) { BusinessPlansView(growth: growth) }
            .fullScreenCover(isPresented: $showPlusPaywall) { SubscriptionView(source: .marketplace) }
            .fullScreenCover(item: $publicPage) { target in
                BusinessPageView(businessID: target.id)
                    .environmentObject(appContainer)
                    .environmentObject(lockManager)
                    .environmentObject(sessionManager)
            }
        }
        .task { await model.load() }
        .task(id: model.profile?.userID) {
            guard workspace == nil, let profile = model.profile else { return }
            await growth.load(isClub: profile.businessKind == .club)
        }
    }

    private var mainContent: some View {
        VStack(spacing: 0) {
            proHeader
            tabRail
            ScrollView(showsIndicators: false) {
                Group {
                    switch tab {
                    case .today: todayView
                    case .growth:
                        if let profile = model.profile {
                            BusinessPromotionPanel(
                                growth: growth,
                                profile: profile,
                                openPublicPage: { publicPage = BusinessPageTarget(id: profile.userID) },
                                openPlans: { showPlans = true },
                                editProfile: { editor = .profile }
                            )
                            BusinessMyClubsCard(memberships: growth.myClubs)
                        }
                    case .offers: BusinessOffersPanel(growth: growth, profile: model.profile) { showPlans = true }
                    case .reviews:
                        if let profile = model.profile { BusinessReviewsPanel(growth: growth, profile: profile) }
                    case .club: BusinessClubPanel(growth: growth)
                    case .leads: leadsView
                    case .calendar: calendarView
                    case .clients: clientsView
                    case .receptionist: receptionistView
                    case .more: moreView
                    }
                }
                .padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 40)
            }.refreshable { await model.load() }
        }
    }

    private var proHeader: some View {
        HStack(spacing: 12) {
            ZStack { RoundedRectangle(cornerRadius: 16).fill(JourneyVisual.lime); Image(systemName: "briefcase.fill").font(.title3.bold()).foregroundStyle(.black) }.frame(width: 50, height: 50)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) { Text(model.profile?.displayName ?? "Sweezy Pro").font(.headline).foregroundStyle(JourneyVisual.primaryText).lineLimit(1); if model.profile?.isVerified == true { Image(systemName: "checkmark.seal.fill").foregroundStyle(Theme.Colors.textPrimary) } }
                Text(profileStatus).font(.caption).foregroundStyle(profileStatusColor)
            }
            Spacer()
            if workspace == nil { Button { editor = .profile } label: { Image(systemName: "slider.horizontal.3").foregroundStyle(JourneyVisual.primaryText).frame(width: 42, height: 42).background(Theme.Colors.card).clipShape(Circle()) } }
        }.padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 12).background(Theme.Colors.card)
    }

    private var tabRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(availableTabs) { item in
                    Button { withAnimation(.snappy) { tab = item } } label: {
                        Label(item.title, systemImage: item.icon).font(.caption.weight(.bold)).padding(.horizontal, 14).frame(height: 44)
                            .foregroundStyle(tab == item ? .black : JourneyVisual.primaryText).background(tab == item ? JourneyVisual.lime : JourneyVisual.softSurface, in: Capsule())
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 18).padding(.bottom, 10)
        }.background(Theme.Colors.card)
    }

    private var todayView: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                Text("СЬОГОДНІ У БІЗНЕСІ".localized).font(.caption.bold()).tracking(2).foregroundStyle(Theme.Colors.textPrimary)
                Text(todayHeadline).font(.system(size: 25, weight: .bold, design: .default)).foregroundStyle(JourneyVisual.primaryText)
                Text(todayAdvice).foregroundStyle(JourneyVisual.secondaryText)
            }
            metricsGrid
            if let next = model.dashboard?.bookings.first(where: { $0.startsAt >= Date() }) { nextBookingCard(next) }
            if let lead = model.dashboard?.leads.first(where: { $0.status == "new" }) { nextLeadCard(lead) }
            businessHealth
        }
    }

    private var metricsGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 11) {
            metric("Нові заявки".localized, model.dashboard?.openLeads ?? 0, "bubble.left.and.exclamationmark.bubble.right.fill", JourneyCategoryPalette.lime)
            metric("Записи сьогодні".localized, model.dashboard?.bookingsToday ?? 0, "calendar.badge.clock", JourneyCategoryPalette.teal)
            metric("Перегляди".localized, model.dashboard?.totalViews ?? listings.reduce(0) { $0 + $1.viewCount }, "eye.fill", JourneyCategoryPalette.sky)
            metric("Конверсія".localized, model.dashboard?.conversionPercent ?? 0, "chart.line.uptrend.xyaxis", JourneyCategoryPalette.sand, suffix: "%")
        }
    }

    private func metric(_ title: String, _ value: Int, _ icon: String, _ swatch: JourneyCategorySwatch, suffix: String = "") -> some View {
        VStack(alignment: .leading, spacing: 12) {
            JourneyCategoryIcon(symbol: icon, swatch: swatch, size: 36)
            Text("\(value)\(suffix)").font(.system(size: 23, weight: .bold, design: .default)).foregroundStyle(JourneyVisual.primaryText)
            Text(title).font(.caption).foregroundStyle(JourneyVisual.secondaryText)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16).proCard()
    }

    private func nextBookingCard(_ booking: BusinessBooking) -> some View {
        Button { tab = .calendar } label: {
            HStack(spacing: 14) {
                ProDateBadge(date: booking.startsAt)
                VStack(alignment: .leading, spacing: 4) { Text("Наступний запис".localized).font(.caption.bold()).foregroundStyle(Theme.Colors.textPrimary); Text(booking.customerName).font(.headline).foregroundStyle(JourneyVisual.primaryText); Text(booking.startsAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: AppLanguage.current.locale))).font(.caption).foregroundStyle(JourneyVisual.secondaryText) }
                Spacer(); Image(systemName: "arrow.right").foregroundStyle(Theme.Colors.textPrimary)
            }.padding(16).proCard(stroke: JourneyVisual.lime.opacity(0.28))
        }.buttonStyle(.plain)
    }

    private func nextLeadCard(_ lead: BusinessLead) -> some View {
        Button { Task { await openConversation(lead) } } label: {
            HStack(spacing: 14) {
                Image(systemName: "person.crop.circle.badge.exclamationmark").font(.title2).foregroundStyle(.black).frame(width: 50, height: 50).background(JourneyVisual.lime).clipShape(RoundedRectangle(cornerRadius: 15))
                VStack(alignment: .leading, spacing: 4) { Text("Потрібна відповідь".localized).font(.caption.bold()).foregroundStyle(Theme.Colors.textPrimary); Text(lead.customerName).font(.headline).foregroundStyle(JourneyVisual.primaryText); Text(lead.nextAction ?? "Відкрити діалог".localized).font(.caption).foregroundStyle(JourneyVisual.secondaryText).lineLimit(1) }
                Spacer(); Image(systemName: "message.fill").foregroundStyle(Theme.Colors.textPrimary)
            }.padding(16).proCard(stroke: JourneyVisual.lime.opacity(0.28))
        }.buttonStyle(.plain)
    }

    private var businessHealth: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Стан бізнесу".localized).font(.title3.bold()).foregroundStyle(JourneyVisual.primaryText)
            healthRow("Швидкість відповіді".localized, model.dashboard?.responseRatePercent ?? 0)
            healthRow("Заповнення профілю".localized, profileCompletion)
            healthRow("Активні послуги".localized, min(100, model.services.filter(\.isActive).count * 25))
        }.padding(17).proCard()
    }

    private func healthRow(_ title: String, _ value: Int) -> some View {
        VStack(spacing: 7) {
            HStack { Text(title).font(.subheadline).foregroundStyle(JourneyVisual.secondaryText); Spacer(); Text("\(value)%").font(.caption.bold()).foregroundStyle(Theme.Colors.textPrimary) }
            GeometryReader { geo in Capsule().fill(JourneyVisual.softBorder).overlay(alignment: .leading) { Capsule().fill(JourneyVisual.lime).frame(width: geo.size.width * CGFloat(value) / 100) } }.frame(height: 5)
        }
    }

    private var leadsView: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionTitle("Заявки".localized, "Веди клієнта від першого повідомлення до виконаної роботи".localized)
            if model.leads.isEmpty { proEmpty("Нових заявок немає".localized, "Звернення з Marketplace автоматично з’являться тут.".localized, "bubble.left.and.bubble.right") }
            ForEach(model.leads) { lead in
                VStack(alignment: .leading, spacing: 12) {
                    HStack { VStack(alignment: .leading, spacing: 3) { Text(lead.customerName).font(.headline).foregroundStyle(JourneyVisual.primaryText); Text(lead.source.capitalized).font(.caption).foregroundStyle(JourneyVisual.secondaryText) }; Spacer(); ProStatusPill(status: lead.status) }
                    if let action = lead.nextAction { Label(action, systemImage: "arrow.turn.down.right").font(.caption).foregroundStyle(JourneyVisual.secondaryText) }
                    HStack {
                        if workspace == nil, lead.conversationID != nil { Button("Відкрити чат".localized) { Task { await openConversation(lead) } }.buttonStyle(ProOutlineButton()) }
                        Menu("Змінити етап".localized) { ForEach(ProLeadStage.allCases) { stage in Button(stage.title) { Task { await model.changeLead(lead, to: stage.rawValue) } } } }.buttonStyle(ProLimeButton()).disabled(model.isReadOnly)
                    }
                }.padding(16).proCard(stroke: lead.status == "new" ? JourneyVisual.lime.opacity(0.35) : .clear)
            }
        }
    }

    private var calendarView: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack { sectionTitle("Календар".localized, "Записи, нагадування та статуси".localized); Spacer(); plusButton { editor = .booking } }
            if model.bookings.isEmpty { proEmpty("Календар порожній".localized, "Створи перший запис або перетвори заявку на бронювання.".localized, "calendar.badge.plus") }
            ForEach(model.bookings.sorted { $0.startsAt < $1.startsAt }) { booking in
                HStack(alignment: .top, spacing: 14) {
                    ProDateBadge(date: booking.startsAt)
                    VStack(alignment: .leading, spacing: 5) { Text(booking.customerName).font(.headline).foregroundStyle(JourneyVisual.primaryText); Text(booking.startsAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: AppLanguage.current.locale))).foregroundStyle(JourneyVisual.secondaryText); if let location = booking.location, !location.isEmpty { Label(location, systemImage: "mappin").font(.caption).foregroundStyle(JourneyVisual.secondaryText) } }
                    Spacer(); Menu { ForEach(["confirmed", "completed", "cancelled", "no_show"], id: \.self) { status in Button(BusinessBooking.ownerStatus(status)) { Task { await model.changeBooking(booking, to: status) } } } } label: { ProStatusPill(status: booking.status) }.disabled(model.isReadOnly)
                }.padding(16).proCard()
            }
        }
    }

    private var clientsView: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack { sectionTitle("Клієнти".localized, "Історія, нотатки та повторні звернення".localized); Spacer(); plusButton { editor = .client } }
            if model.clients.isEmpty { proEmpty("Клієнтів ще немає".localized, "Додай клієнта вручну або створи його із заявки.".localized, "person.2") }
            ForEach(model.clients) { client in
                HStack(spacing: 13) {
                    Text(client.displayName.prefix(1).uppercased()).font(.title3.bold()).foregroundStyle(.black).frame(width: 48, height: 48).background(JourneyVisual.lime).clipShape(Circle())
                    VStack(alignment: .leading, spacing: 3) { Text(client.displayName).font(.headline).foregroundStyle(JourneyVisual.primaryText); Text("business.client.summary".localized(with: client.completedCount, String(format: "%.0f", Double(client.totalSpendCents) / 100))).font(.caption).foregroundStyle(JourneyVisual.secondaryText) }
                    Spacer(); Image(systemName: "chevron.right").foregroundStyle(JourneyVisual.secondaryText)
                }.padding(15).proCard()
            }
        }
    }

    @ViewBuilder
    private var receptionistView: some View {
        if growth.tier < .business {
            VStack(alignment: .leading, spacing: 16) {
                sectionTitle("AI-рецепціоніст".localized, "Знає твої послуги, правила й стиль спілкування".localized)
                Button { showPlans = true } label: {
                    proAction("business.plans.ai_locked".localized, "lock.fill", "business.plans.ai_locked_subtitle".localized)
                }.buttonStyle(.plain)
            }
        } else {
            unlockedReceptionistView
        }
    }

    private var unlockedReceptionistView: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionTitle("AI-рецепціоніст".localized, "Знає твої послуги, правила й стиль спілкування".localized)
            HStack(spacing: 13) {
                ZStack { Circle().fill(JourneyVisual.lime); Image(systemName: "sparkles").font(.title2.bold()).foregroundStyle(.black) }.frame(width: 58, height: 58)
                VStack(alignment: .leading, spacing: 4) { Text(model.aiSettings.aiEnabled ? "Рецепціоніст активний".localized : "Рецепціоніст вимкнений".localized).font(.headline).foregroundStyle(JourneyVisual.primaryText); Text(model.aiSettings.aiAutoReply ? "Автовідповіді увімкнені".localized : "Відповіді спочатку підтверджуєш ти".localized).font(.caption).foregroundStyle(JourneyVisual.secondaryText) }
                Spacer(); Toggle("", isOn: Binding(get: { model.aiSettings.aiEnabled }, set: { model.aiSettings.aiEnabled = $0; Task { await model.saveAI() } })).labelsHidden().tint(JourneyVisual.lime)
            }.padding(17).proCard(stroke: JourneyVisual.lime.opacity(0.35))
            NavigationLink { AIReceptionistSettingsView(model: model) } label: { proAction("Налаштувати характер і знання".localized, "slider.horizontal.3", "Факти, правила, мови, тон та передача людині".localized) }.buttonStyle(.plain)
            NavigationLink { AIReceptionistTestView(model: model) } label: { proAction("Протестувати відповідь".localized, "message.badge.waveform", "Напиши запит клієнта й перевір результат".localized) }.buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 10) { Label("Контроль власника".localized, systemImage: "hand.raised.fill").foregroundStyle(Theme.Colors.textPrimary).font(.headline); Text("AI не вигадує ціни, не підтверджує вільний час і передає тобі скарги, повернення коштів та складні випадки.".localized).foregroundStyle(JourneyVisual.secondaryText).font(.subheadline) }.padding(17).proCard()
        }
    }

    private var moreView: some View {
        VStack(alignment: .leading, spacing: 18) {
            sectionTitle("Керування".localized, "Усе, що формує роботу твого бізнесу".localized)
            proGroup("Послуги".localized, count: model.services.count, icon: "square.grid.2x2.fill", action: { editor = .service }) { ForEach(model.services.prefix(4)) { item in ProCompactRow(title: item.title, subtitle: "%@ хв · %@".localized(with: "\(item.durationMinutes)", "\(item.priceText)"), active: item.isActive) } }
            Button { editor = .availability } label: { proAction("Графік роботи".localized, "clock.fill", "%@ активних часових вікон".localized(with: "\(model.availability.count)")) }.buttonStyle(.plain)
            proGroup("Швидкі відповіді".localized, count: model.quickReplies.count, icon: "text.bubble.fill", action: { editor = .quickReply }) { ForEach(model.quickReplies.prefix(3)) { item in ProCompactRow(title: item.title, subtitle: item.body, active: item.isActive) } }
            if Sales.isOpen || growth.tier >= .business { proGroup("Команда".localized, count: model.team.count, icon: "person.3.fill", action: { editor = .team }) { ForEach(model.team.prefix(3)) { item in ProCompactRow(title: item.displayName, subtitle: "\(item.role) · \(item.status)", active: item.status == "active") } } }
            if Sales.isOpen || growth.tier >= .pro { documentsGroup }
            if Sales.isOpen || SubscriptionManager.shared.isPremium { promotionGroup }
        }
    }

    private var documentsGroup: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Label("Документи".localized, systemImage: "doc.text.fill").font(.headline).foregroundStyle(JourneyVisual.primaryText); Spacer(); Text("\(model.documents.count)").foregroundStyle(Theme.Colors.textPrimary); plusButton { editor = .document } }
            Text("Пропозиції, підтвердження та рахунки зберігаються тут.".localized).font(.caption).foregroundStyle(JourneyVisual.secondaryText)
            ForEach(model.documents.prefix(3)) { item in
                ProCompactRow(
                    title: item.title,
                    subtitle: "\(item.number) · CHF \(String(format: "%.2f", Double(item.totalCents) / 100))",
                    active: item.status == "paid"
                )
            }
        }.padding(17).proCard()
    }

    private var promotionGroup: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Просування".localized).font(.headline).foregroundStyle(JourneyVisual.primaryText)
            ForEach(listings.filter { $0.status == .approved }) { listing in HStack { Text(listing.title).foregroundStyle(JourneyVisual.primaryText).lineLimit(1); Spacer(); Button(listing.isFeatured ? "Активне".localized : "Підняти".localized) { Task { await promote(listing) } }.font(.caption.bold()).foregroundStyle(.black).padding(.horizontal, 12).padding(.vertical, 8).background(JourneyVisual.lime, in: Capsule()).disabled(listing.isFeatured) } }
        }.padding(17).proCard()
    }

    private func proGroup<Content: View>(_ title: String, count: Int, icon: String, action: @escaping () -> Void, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) { HStack { Label(title, systemImage: icon).font(.headline).foregroundStyle(JourneyVisual.primaryText); Spacer(); Text("\(count)").foregroundStyle(Theme.Colors.textPrimary); plusButton(action) }; content() }.padding(17).proCard()
    }
    private func proAction(_ title: String, _ icon: String, _ subtitle: String) -> some View { HStack(spacing: 14) { Image(systemName: icon).font(.title3.bold()).foregroundStyle(.black).frame(width: 48, height: 48).background(JourneyVisual.lime).clipShape(RoundedRectangle(cornerRadius: 15)); VStack(alignment: .leading, spacing: 3) { Text(title).font(.headline).foregroundStyle(JourneyVisual.primaryText); Text(subtitle).font(.caption).foregroundStyle(JourneyVisual.secondaryText).lineLimit(2) }; Spacer(); Image(systemName: "arrow.right").foregroundStyle(Theme.Colors.textPrimary) }.padding(16).proCard() }
    private func sectionTitle(_ title: String, _ subtitle: String) -> some View { VStack(alignment: .leading, spacing: 4) { Text(title).font(.system(size: 27, weight: .black, design: .default)).foregroundStyle(JourneyVisual.primaryText); Text(subtitle).font(.subheadline).foregroundStyle(JourneyVisual.secondaryText) } }
    private func proEmpty(_ title: String, _ subtitle: String, _ icon: String) -> some View { VStack(spacing: 12) { Image(systemName: icon).font(.largeTitle).foregroundStyle(Theme.Colors.textPrimary); Text(title).font(.headline).foregroundStyle(JourneyVisual.primaryText); Text(subtitle).font(.subheadline).foregroundStyle(JourneyVisual.secondaryText).multilineTextAlignment(.center) }.frame(maxWidth: .infinity).padding(30).proCard() }
    private func plusButton(_ action: @escaping () -> Void) -> some View { Button(action: action) { Image(systemName: "plus").font(.headline).foregroundStyle(.black).frame(width: 38, height: 38).background(JourneyVisual.lime).clipShape(Circle()) } }
    private var todayHeadline: String { (model.dashboard?.openLeads ?? 0) > 0 ? "Є клієнти, які чекають".localized : "Бізнес під контролем".localized }
    private var todayAdvice: String { (model.dashboard?.openLeads ?? 0) > 0 ? "Відповідай швидше — це напряму впливає на конверсію.".localized : "Нові заявки, записи й важливі дії з’являться тут.".localized }
    private var profileCompletion: Int { guard let p = model.profile else { return 0 }; return [!p.displayName.isEmpty, !p.description.isEmpty, !p.languages.isEmpty, !p.deliveryModes.isEmpty, p.phone != nil || p.email != nil, p.logoURL != nil].filter { $0 }.count * 100 / 6 }
    private var profileStatus: String { switch model.profile?.status { case "approved": (Sales.isOpen ? "business.status.approved_plan".localized(with: growth.tier.title) : "business.status.approved".localized); case "pending": "Профіль на перевірці".localized; case "rejected": "Потрібні зміни".localized; case "suspended": "Профіль призупинено".localized; default: "Чернетка профілю".localized } }
    private var profileStatusColor: Color { model.profile?.status == "approved" ? JourneyVisual.accentText : .orange }
    private var availableTabs: [ProTab] {
        guard workspace == nil else { return [.today, .leads, .calendar, .clients] }
        return ProTab.allCases.filter { tab in
            switch tab {
            case .club: return model.profile?.businessKind == .club
            case .offers: return Sales.isOpen || growth.tier >= .pro
            case .receptionist: return Sales.isOpen || growth.tier >= .business
            default: return true
            }
        }
    }
    private func openConversation(_ lead: BusinessLead) async { guard let id = lead.conversationID else { return }; do { selectedConversation = try await ChatAPI.conversation(id: id) } catch { model.error = error.localizedDescription } }
    /// Promotion is a Plus feature: without it (or before the server confirms it) open the paywall,
    /// which shows a Plus member why the server has not unlocked it yet.
    private func promote(_ listing: ServiceListing) async {
        guard SubscriptionManager.shared.isPremium else { showPlusPaywall = true; return }
        do {
            onPromoted(try await APIClient.promoteListing(id: listing.id))
        } catch let error as NSError where error.code == 402 {
            await SubscriptionManager.shared.refreshEntitlements()
            showPlusPaywall = true
        } catch {
            model.error = error.localizedDescription
        }
    }
}

@MainActor final class BusinessProViewModel: ObservableObject {
    let workspace: BusinessWorkspace?
    @Published var profile: BusinessProfile?
    @Published var dashboard: BusinessProDashboard?
    @Published var services: [BusinessServiceItem] = []
    @Published var availability: [BusinessAvailabilityRule] = []
    @Published var leads: [BusinessLead] = []
    @Published var bookings: [BusinessBooking] = []
    @Published var clients: [BusinessClientItem] = []
    @Published var quickReplies: [BusinessQuickReply] = []
    @Published var team: [BusinessTeamMember] = []
    @Published var documents: [BusinessDocumentItem] = []
    @Published var aiSettings: BusinessAISettings = .empty
    @Published var isLoading = false
    @Published var error: String?

    init(workspace: BusinessWorkspace? = nil) { self.workspace = workspace }
    var isReadOnly: Bool { workspace?.role == "viewer" }

    func load() async {
        isLoading = true; defer { isLoading = false }
        do {
            let result = if let workspace { try await BusinessProAPI.workspaceDashboard(ownerID: workspace.ownerUserID) } else { try await BusinessProAPI.dashboard() }
            dashboard = result; profile = result.profile; leads = result.leads; bookings = result.bookings; quickReplies = result.quickReplies
            // The dashboard brings only the last few customers. They must not push the full list off the screen while it loads.
            if workspace != nil || clients.isEmpty { clients = result.clients }
            if workspace == nil {
                async let servicesTask = BusinessProAPI.services(); async let availabilityTask = BusinessProAPI.availability(); async let settingsTask = BusinessProAPI.aiSettings(); async let teamTask = BusinessProAPI.team(); async let docsTask = BusinessProAPI.documents(); async let clientsTask = BusinessProAPI.clients()
                services = try await servicesTask; availability = try await availabilityTask; aiSettings = try await settingsTask; team = try await teamTask; documents = try await docsTask; clients = try await clientsTask
            }
        } catch { if (error as NSError).code == 404 { profile = nil; dashboard = nil } else { self.error = error.localizedDescription } }
    }
    func saveProfile(_ payload: BusinessProfilePayload, submit: Bool) async -> Bool { do { profile = try await BusinessProAPI.saveProfile(payload); if submit { profile = try await BusinessProAPI.submitProfile() }; await load(); return true } catch { self.error = error.localizedDescription; return false } }
    @discardableResult func saveAI(_ settings: BusinessAISettings? = nil) async -> Bool {
        do {
            aiSettings = try await BusinessProAPI.saveAISettings(settings ?? aiSettings)
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }
    func addService(_ payload: BusinessServicePayload) async -> Bool { do { services.insert(try await BusinessProAPI.createService(payload), at: 0); return true } catch { self.error = error.localizedDescription; return false } }
    func updateService(id: String, _ changes: BusinessServiceChanges) async -> Bool {
        do {
            let updated = try await BusinessProAPI.updateService(id: id, payload: changes)
            if let index = services.firstIndex(where: { $0.id == id }) { services[index] = updated }
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }
    func addBooking(_ payload: BusinessBookingPayload) async -> Bool { do { bookings.append(try await BusinessProAPI.createBooking(payload)); await load(); return true } catch { self.error = error.localizedDescription; return false } }
    func addClient(_ payload: BusinessClientPayload) async -> Bool { do { clients.insert(try await BusinessProAPI.createClient(payload), at: 0); return true } catch { self.error = error.localizedDescription; return false } }
    func addQuickReply(_ payload: BusinessQuickReplyPayload) async -> Bool { do { quickReplies.append(try await BusinessProAPI.createQuickReply(payload)); return true } catch { self.error = error.localizedDescription; return false } }
    func addTeam(_ payload: BusinessTeamPayload) async -> Bool { do { team.append(try await BusinessProAPI.addTeamMember(payload)); return true } catch { self.error = error.localizedDescription; return false } }
    func addDocument(_ payload: BusinessDocumentPayload) async -> Bool { do { documents.insert(try await BusinessProAPI.createDocument(payload), at: 0); return true } catch { self.error = error.localizedDescription; return false } }
    func saveAvailability(_ payload: [BusinessAvailabilityPayload]) async -> Bool { do { availability = try await BusinessProAPI.saveAvailability(payload); return true } catch { self.error = error.localizedDescription; return false } }
    func changeLead(_ lead: BusinessLead, to status: String) async { do { let payload = BusinessLeadUpdatePayload(status: status); let updated = if let workspace { try await BusinessProAPI.updateWorkspaceLead(ownerID: workspace.ownerUserID, id: lead.id, payload: payload) } else { try await BusinessProAPI.updateLead(id: lead.id, payload: payload) }; if let i = leads.firstIndex(where: { $0.id == lead.id }) { leads[i] = updated } } catch { self.error = error.localizedDescription } }
    func changeBooking(_ booking: BusinessBooking, to status: String) async { do { let updated = if let workspace { try await BusinessProAPI.updateWorkspaceBooking(ownerID: workspace.ownerUserID, id: booking.id, status: status) } else { try await BusinessProAPI.updateBooking(id: booking.id, status: status) }; if let i = bookings.firstIndex(where: { $0.id == booking.id }) { bookings[i] = updated } } catch { self.error = error.localizedDescription } }
}

private enum ProTab: String, CaseIterable, Identifiable { case today, growth, leads, calendar, clients, offers, reviews, club, receptionist, more; var id: String { rawValue }; var title: String { switch self { case .today: "Сьогодні".localized; case .growth: "business.tab.growth".localized; case .leads: "Заявки".localized; case .calendar: "Календар".localized; case .clients: "Клієнти".localized; case .offers: "business.tab.offers".localized; case .reviews: "business.tab.reviews".localized; case .club: "business.tab.club".localized; case .receptionist: "AI"; case .more: "Ще".localized } }; var icon: String { switch self { case .today: "sparkles"; case .growth: "chart.line.uptrend.xyaxis"; case .leads: "rectangle.3.group.bubble.left.fill"; case .calendar: "calendar"; case .clients: "person.2.fill"; case .offers: "tag.fill"; case .reviews: "star.bubble.fill"; case .club: "person.3.fill"; case .receptionist: "waveform.and.mic"; case .more: "square.grid.2x2" } } }
private enum ProSheet: String, Identifiable { case profile, service, booking, client, quickReply, team, availability, document; var id: String { rawValue } }
private enum ProLeadStage: String, CaseIterable, Identifiable { case new, replied, qualifying, quoted, booked, completed, lost; var id: String { rawValue }; var title: String { switch self { case .new: "Нова".localized; case .replied: "Відповіли".localized; case .qualifying: "Уточнення".localized; case .quoted: "Пропозиція".localized; case .booked: "Заброньовано".localized; case .completed: "Виконано".localized; case .lost: "Втрачено".localized } } }
private struct ProStatusPill: View { let status: String; var body: some View { Text(label).font(.caption2.bold()).padding(.horizontal, 9).padding(.vertical, 6).foregroundStyle(color).background(color.opacity(0.13), in: Capsule()) }; private var label: String { switch status { case "new": "НОВА".localized; case "replied": "ВІДПОВІЛИ".localized; case "qualifying": "УТОЧНЕННЯ".localized; case "quoted": "ПРОПОЗИЦІЯ".localized; case "booked", "confirmed": "ЗАПИС".localized; case "completed": "ГОТОВО".localized; case "cancelled": "СКАСОВАНО".localized; case "no_show": "НЕ ПРИЙШОВ".localized; default: status.uppercased() } }; private var color: Color { ["new", "requested"].contains(status) ? JourneyVisual.lime : (status == "completed" ? .green : (["cancelled", "lost", "no_show"].contains(status) ? .red : .cyan)) } }
private struct ProDateBadge: View { let date: Date; var body: some View { VStack(spacing: 1) { Text(date.formatted(.dateTime.day().locale(AppLanguage.current.locale))).font(.title2.weight(.black)); Text(date.formatted(.dateTime.month(.abbreviated).locale(AppLanguage.current.locale))).font(.caption2.bold()).textCase(.uppercase) }.foregroundStyle(.black).frame(width: 54, height: 58).background(JourneyVisual.lime).clipShape(RoundedRectangle(cornerRadius: 15)) } }
private struct ProCompactRow: View { let title: String; let subtitle: String; let active: Bool; var body: some View { HStack { Circle().fill(active ? JourneyVisual.lime : JourneyVisual.softBorder).frame(width: 7, height: 7); VStack(alignment: .leading, spacing: 2) { Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(JourneyVisual.primaryText); Text(subtitle).font(.caption).foregroundStyle(JourneyVisual.secondaryText).lineLimit(1) }; Spacer() }.padding(.vertical, 3) } }
private struct ProLimeButton: ButtonStyle { func makeBody(configuration: Configuration) -> some View { configuration.label.font(.caption.bold()).foregroundStyle(.black).padding(.horizontal, 14).frame(height: 38).background(JourneyVisual.lime.opacity(configuration.isPressed ? 0.7 : 1), in: Capsule()) } }
private struct ProOutlineButton: ButtonStyle { func makeBody(configuration: Configuration) -> some View { configuration.label.font(.caption.bold()).foregroundStyle(JourneyVisual.primaryText).padding(.horizontal, 14).frame(height: 38).background(JourneyVisual.primaryText.opacity(configuration.isPressed ? 0.14 : 0.08), in: Capsule()) } }
private extension View { func proCard(stroke: Color = JourneyVisual.softBorder) -> some View { background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 22)).overlay(RoundedRectangle(cornerRadius: 22).stroke(stroke)) } }
