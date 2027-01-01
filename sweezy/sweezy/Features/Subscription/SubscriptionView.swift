import StoreKit
import SwiftUI
import UIKit

/// Where the paywall was opened from. Each trigger has its own case so the funnel shows which
/// moment sells, and the paywall headline speaks to what the person was just trying to do.
enum SubscriptionSource: String {
    case home
    case cv
    case profile
    case letters
    case careerKit = "career_kit"
    case interview
    case trainer
    case jobs
    case people
    case events
    case marketplace
    case discovery
    case guides
}

struct SubscriptionView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var manager = SubscriptionManager.shared
    /// Annual is the default: it is the better deal, and it is what most people keep.
    @State private var selectedProductID = SubscriptionManager.ProductID.yearly
    @State private var purchaseSucceeded = false
    /// What came of a purchase, a restore or a retry. An alert, so it is seen from any scroll position.
    @State private var notice: String?
    @State private var isRestoring = false

    let source: SubscriptionSource
    private let isOnSale: Bool

    init(source: SubscriptionSource = .profile, isOnSale: Bool = Sales.isOpen) {
        self.source = source
        self.isOnSale = isOnSale
    }

    var body: some View {
        // A member keeps the page that shows what they have and how to end it.
        if isOnSale || manager.isPremium { store } else { FreeLimitView(source: source) { dismiss() } }
    }

    private var store: some View {
        GeometryReader { geometry in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    if isFestive {
                        FestiveGarland(scallops: 4, sag: 18)
                            .padding(.bottom, 4)
                    }
                    if showsMemberView {
                        memberHeader.padding(.top, 18)
                        if let issue = manager.serverSyncIssue {
                            syncNotice(issue).padding(.top, 20)
                        }
                        benefits.padding(.top, 26)
                        manageSection.padding(.top, 24)
                        legalLinks.padding(.top, 10).padding(.bottom, 20)
                    } else {
                        heroStage
                        headline.padding(.top, 22)
                        benefits.padding(.top, 26)
                        if !manager.productsUnavailable {
                            plans.padding(.top, 28)
                            if hasSelectedFreeTrial {
                                trialTimeline
                                    .padding(.top, 14)
                                    .transition(.opacity.combined(with: .move(edge: .top)))
                            }
                        }
                        purchaseDetails.padding(.top, 16)
                        legalLinks.padding(.top, 10).padding(.bottom, 20)
                    }
                }
                .frame(width: geometry.size.width)
                .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86), value: selectedProductID)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .accessibilityIdentifier("subscription.paywall")
        }
        .safeAreaInset(edge: .top, spacing: 0) { topBar.background(pageBackground) }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !showsMemberView { stickyPurchaseButton }
        }
        .background(JourneyPageBackground(garland: false))
        .sensoryFeedback(.selection, trigger: selectedProductID)
        .task {
            APIClient.logPaywall(eventType: "view", context: source.rawValue)
            TelemetryService.current?.track(.paywallViewed, source: "paywall", meta: ["context": source.rawValue])
            await manager.load()
        }
        .onChange(of: manager.products, initial: true) { _, products in
            // Never leave a plan selected that is not on sale in this storefront.
            guard let first = products.first, !products.contains(where: { $0.id == selectedProductID }) else { return }
            selectedProductID = first.id
        }
        .alert("Sweezy Plus", isPresented: $purchaseSucceeded) {
            // Not confirmed yet: stay on the member screen, which explains why and offers a retry.
            Button("Готово".localized) { if manager.serverSyncIssue == nil { dismiss() } }
        } message: {
            Text(manager.serverSyncIssue == nil
                 ? "Підписку активовано на всіх ваших пристроях Apple.".localized
                 : "paywall.member.purchase_pending".localized)
        }
        .alert("Sweezy Plus", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } }), presenting: notice) { _ in
            Button("common.ok".localized, role: .cancel) {}
        } message: { Text($0) }
    }

    private var pageBackground: Color { JourneyVisual.pageBackground }
    private var primaryText: Color { JourneyVisual.primaryText }
    private var secondaryText: Color { JourneyVisual.secondaryText }
    private var softBorder: Color { JourneyVisual.softBorder }
    private var readableAccent: Color { JourneyVisual.accentText }

    // MARK: - Top bar

    private var topBar: some View {
        HStack {
            Button {
                APIClient.logPaywall(eventType: "dismiss", context: source.rawValue)
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(primaryText)
                    .frame(width: 44, height: 44)
                    .background(Theme.Colors.card)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(softBorder, lineWidth: 1))
            }
            .accessibilityLabel("Закрити".localized)
            .accessibilityIdentifier("subscription.close")

            Spacer()

            Button {
                Task { await restore() }
            } label: {
                Label("Відновити покупки".localized, systemImage: "clock.arrow.circlepath")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(primaryText)
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(Theme.Colors.card)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(softBorder, lineWidth: 1))
            }
            .disabled(isRestoring)
            .accessibilityIdentifier("subscription.restore")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
    }

    // MARK: - Hero

    /// Mascot celebrating on a lime stage, with the four things people buy Plus for
    /// pinned beside it as stickers. Decorative: the same facts are in the list below.
    private var heroStage: some View {
        JourneyMascotStage(
            pose: .celebrate,
            stickers: [
                JourneyStageSticker(icon: "envelope.open.fill", title: "paywall.sticker.letters".localized, swatch: JourneyCategoryPalette.lime),
                JourneyStageSticker(icon: "wand.and.stars", title: "paywall.sticker.career".localized, swatch: JourneyCategoryPalette.sky),
                JourneyStageSticker(icon: "doc.text.fill", title: "CV і листи".localized, swatch: JourneyCategoryPalette.sand),
                JourneyStageSticker(icon: "megaphone.fill", title: "paywall.sticker.promo".localized, swatch: JourneyCategoryPalette.coral)
            ]
        )
        .padding(.horizontal, 18)
    }

    /// 1 December – 7 January: string of lights, a New Year chip and, on the general paywall, a New Year title.
    private var isFestive: Bool { festiveDecor && FestiveSeason.isSeasonNow }
    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true

    private var festiveChip: some View {
        HStack(spacing: 6) {
            Image(systemName: "snowflake")
            Text("festive.paywall.chip".localized.uppercased())
        }
        .font(.system(size: 10, weight: .black))
        .foregroundColor(JourneyVisual.lime)
        .padding(.horizontal, 11)
        .frame(height: 28)
        .background(Theme.Colors.ink)
        .clipShape(Capsule())
        .accessibilityIdentifier("subscription.festive")
    }

    private var festiveTitle: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Sweezy+")
                .foregroundColor(primaryText)
            LimeMark(text: "festive.paywall.title".localized(with: "\(FestiveSeason.newYear(for: Date()))"))
        }
        .font(.largeTitle.bold())
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var headline: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isFestive {
                festiveChip
            }
            HStack(spacing: 8) {
                Label("PLUS", systemImage: "sparkles")
                if let days = selectedTrialDays {
                    Text("paywall.trial.badge".localized(with: "\(days)"))
                }
            }
            .font(.system(size: 10, weight: .black))
            .foregroundColor(.black)
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(JourneyVisual.lime)
            .clipShape(Capsule())

            if let pitch = contextualPitch {
                VStack(alignment: .leading, spacing: 8) {
                    Text(pitch.title)
                        .font(.largeTitle.bold())
                        .foregroundColor(primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(pitch.subtitle)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    if let usage = usageNote {
                        Label(usage, systemImage: "hourglass")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(readableAccent)
                            .padding(.top, 2)
                    }
                }
            } else {
                if isFestive {
                    festiveTitle
                } else {
                    VStack(alignment: .leading, spacing: -2) {
                        Text("\(selectedCountry.name).")
                            .foregroundColor(primaryText)
                        Text("Твій маршрут.".localized)
                            .foregroundColor(readableAccent)
                    }
                    .font(.largeTitle.bold())
                    .fixedSize(horizontal: false, vertical: true)
                }

                // Honest about what stays free: trust is what converts this audience.
                Text("paywall.default.subtitle".localized)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 22)
    }

    // MARK: - Plus member

    /// Someone who already has Plus sees what it unlocks and how to manage it, never a sales pitch.
    private var showsMemberView: Bool { manager.isPremium && !purchaseSucceeded }

    private var memberHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("paywall.member.badge".localized, systemImage: "sparkles")
                .font(.system(size: 10, weight: .black))
                .foregroundColor(.black)
                .padding(.horizontal, 11)
                .frame(height: 28)
                .background(JourneyVisual.lime)
                .clipShape(Capsule())

            VStack(alignment: .leading, spacing: 4) {
                Text("Sweezy Plus")
                    .foregroundColor(primaryText)
                LimeMark(text: "paywall.member.title".localized)
            }
            .font(.largeTitle.bold())
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            Text(manager.planDetails)
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(secondaryText)
                .accessibilityIdentifier("subscription.member.plan")
        }
        .padding(.horizontal, 22)
        .accessibilityIdentifier("subscription.member")
    }

    /// Apple took the payment but the server has not unlocked letters, CV and career tools yet.
    private func syncNotice(_ issue: SubscriptionManager.ServerSyncIssue) -> some View {
        let copy: (icon: String, title: String, text: String) = {
            switch issue {
            case .signInRequired:
                return ("person.crop.circle.badge.exclamationmark", "paywall.member.sync.signin.title".localized, "paywall.member.sync.signin.text".localized)
            case .otherAccount:
                return ("person.2.slash", "paywall.member.sync.other.title".localized, "paywall.member.sync.other.text".localized)
            case .unavailable:
                return ("arrow.triangle.2.circlepath", "paywall.member.sync.pending.title".localized, "paywall.member.sync.pending.text".localized)
            }
        }()
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: copy.icon)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(.black)
                    .frame(width: 38, height: 38)
                    .background(JourneyVisual.lime)
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text(copy.title)
                        .font(.subheadline.bold())
                        .foregroundColor(primaryText)
                    Text(copy.text)
                        .font(.footnote)
                        .foregroundColor(secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if issue != .signInRequired {
                Button {
                    Task { await manager.retryServerConfirmation() }
                } label: {
                    HStack(spacing: 8) {
                        if manager.isConfirmingPurchase {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text("paywall.member.sync.retry".localized)
                    }
                    .font(.subheadline.bold())
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Theme.Colors.ink)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(manager.isConfirmingPurchase)
                .accessibilityIdentifier("subscription.member.retry")
            }
        }
        .padding(16)
        .background(Theme.Colors.card)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(softBorder, lineWidth: 1))
        .padding(.horizontal, 22)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("subscription.member.sync")
    }

    private var manageSection: some View {
        VStack(spacing: 10) {
            if manager.canManageInAppStore {
                Button {
                    Task { await manager.showManageSubscriptions() }
                } label: {
                    HStack {
                        Text("paywall.member.manage".localized)
                            .font(.headline)
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 15, weight: .bold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 20)
                    .frame(maxWidth: .infinity, minHeight: 58)
                    .background(Theme.Colors.ink)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
                .accessibilityIdentifier("subscription.member.manage")

                Text("paywall.member.manage.note".localized)
                    .font(.system(size: 11))
                    .foregroundColor(secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("paywall.member.granted".localized)
                    .font(.footnote)
                    .foregroundColor(secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 22)
    }

    // MARK: - Benefits

    /// Only what Plus really unlocks today (App Review 3.1.2: describe what people get).
    private var benefitItems: [PlusBenefit] {
        let items: [PlusBenefit?] = [
            // Only sold where it exists: the server can have the trainer switched off.
            source == .trainer || TrainerQuotaStore.shared.availability == .open
                ? PlusBenefit(icon: "mic.fill", title: "trainer.paywall.benefit".trainer, text: "trainer.paywall.benefit.text".trainer, swatch: JourneyCategoryPalette.lime)
                : nil,
            PlusBenefit(icon: "envelope.open.fill", title: "paywall.benefit.letters".localized, text: "paywall.benefit.letters.text".localized, swatch: JourneyCategoryPalette.lime),
            PlusBenefit(icon: "wand.and.stars", title: "paywall.benefit.career".localized, text: selectedCountry.jobMarketPhrase, swatch: JourneyCategoryPalette.sky),
            PlusBenefit(icon: "doc.text.fill", title: "paywall.benefit.cv".localized, text: "paywall.benefit.cv.text".localized, swatch: JourneyCategoryPalette.sand),
            selectedCountry == .switzerland
                ? PlusBenefit(icon: "map.fill", title: "paywall.benefit.discovery".localized, text: "paywall.benefit.discovery.text".localized, swatch: JourneyCategoryPalette.teal)
                : nil,
            PlusBenefit(icon: "megaphone.fill", title: "paywall.benefit.market".localized, text: "paywall.benefit.market.text".localized, swatch: JourneyCategoryPalette.lilac)
        ]
        return items.compactMap { $0 }
    }

    private struct Pitch {
        let title: String
        let subtitle: String
    }

    /// Speak to what the person was just doing when the paywall opened.
    private var contextualPitch: Pitch? {
        switch source {
        case .letters:
            return Pitch(title: "paywall.pitch.letters.title".localized, subtitle: "paywall.pitch.letters.subtitle".localized)
        case .careerKit, .interview, .cv, .jobs:
            return Pitch(title: "paywall.pitch.career.title".localized, subtitle: "paywall.pitch.career.subtitle".localized)
        case .trainer:
            return Pitch(title: "trainer.paywall.title".trainer, subtitle: "trainer.paywall.text".trainer)
        case .discovery where selectedCountry == .switzerland:
            return Pitch(title: "paywall.pitch.discovery.title".localized, subtitle: "paywall.pitch.discovery.subtitle".localized)
        case .marketplace:
            return Pitch(title: "paywall.pitch.market.title".localized, subtitle: "paywall.pitch.market.subtitle".localized)
        case .home, .profile, .guides, .discovery, .people, .events:
            return nil
        }
    }

    /// "You've used all 3 free letter explanations", when that is why the paywall opened.
    private var usageNote: String? {
        let feature: String
        let limit: Int
        switch source {
        case .trainer: return TrainerQuotaStore.shared.quota.flatMap { !$0.isPlus && $0.left == 0 ? "trainer.paywall.usage".trainer : nil }
        case .letters: feature = "letter_explain"; limit = 3
        case .careerKit: feature = "career_kit"; limit = 3
        case .interview: feature = "interview_turns"; limit = 14
        case .cv: feature = "cv_tools"; limit = 3
        default: return nil
        }
        guard let left = manager.freeUsesRemaining[feature], left == 0 else { return nil }
        return "paywall.usage.spent".localized(with: "\(limit)")
    }

    private var benefits: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(showsMemberView ? "paywall.member.unlocked".localized : "Що відкриває Plus".localized)
                .font(.title3.bold())
                .foregroundColor(primaryText)

            VStack(spacing: 0) {
                ForEach(Array(benefitItems.enumerated()), id: \.offset) { index, item in
                    benefitRow(item)
                    if index < benefitItems.count - 1 {
                        Divider()
                            .overlay(softBorder)
                            .padding(.leading, 50)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
            .background(Theme.Colors.card)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(softBorder, lineWidth: 1))

            Label(
                "А ще чеклісти й база знань про життя %@".localized(with: selectedCountry.inCountryPhrase),
                systemImage: "plus.circle.fill"
            )
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(secondaryText)
        }
        .padding(.horizontal, 22)
    }

    private func benefitRow(_ item: PlusBenefit) -> some View {
        HStack(spacing: 12) {
            if !dynamicTypeSize.isAccessibilitySize {
                JourneyCategoryIcon(symbol: item.icon, swatch: item.swatch, size: 36)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.subheadline.bold())
                    .foregroundColor(primaryText)
                    .minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
                Text(item.text)
                    .font(.caption)
                    .foregroundColor(secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Image(systemName: "checkmark")
                .font(.system(size: 12, weight: .black))
                .foregroundColor(JourneyVisual.accentStrong)
        }
        .padding(.vertical, 11)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Plans

    private var plans: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Обери план".localized)
                    .font(.title3.bold())
                    .foregroundColor(primaryText)
                Spacer(minLength: 8)
                Label("Оплата через Apple".localized, systemImage: "checkmark.shield.fill")
                    .font(.caption2.bold())
                    .foregroundColor(readableAccent)
            }

            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 14))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
            layout {
                if let yearlyPrice {
                    planCard(
                        id: SubscriptionManager.ProductID.yearly,
                        title: "Щорічно".localized,
                        price: manager.yearlyIntroPrice ?? yearlyPrice,
                        period: manager.yearlyIntroPrice == nil ? "на рік".localized : "paywall.intro.first_year".localized,
                        badge: yearlyIntroBadge ?? yearlyBadge,
                        note: manager.yearlyIntroPrice.map { _ in "paywall.intro.then_year".localized(with: "\(yearlyPrice)") }
                            ?? trialDays(for: SubscriptionManager.ProductID.yearly).map { "paywall.trial.days_free".localized(with: "\($0)") }
                            ?? manager.yearlyPricePerMonth.map { "≈ %@ / міс".localized(with: "\($0)") }
                            ?? ""
                    )
                }
                if let monthlyPrice {
                    planCard(
                        id: SubscriptionManager.ProductID.monthly,
                        title: "Щомісячно".localized,
                        price: monthlyPrice,
                        period: "на місяць".localized,
                        badge: nil,
                        note: trialDays(for: SubscriptionManager.ProductID.monthly).map { "paywall.trial.days_free".localized(with: "\($0)") }
                            ?? "Без зобов’язань".localized
                    )
                }
                if manager.products.isEmpty {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 140)
                }
            }
        }
        .padding(.horizontal, 22)
    }

    private func planCard(id: String, title: String, price: String, period: String, badge: String?, note: String) -> some View {
        let selected = selectedProductID == id
        return Button {
            selectedProductID = id
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center) {
                    Text(title)
                        .font(.subheadline.bold())
                        .foregroundColor(primaryText)
                    Spacer(minLength: 6)
                    ZStack {
                        Circle()
                            .stroke(selected ? Color.clear : softBorder, lineWidth: 1.5)
                        if selected {
                            Circle().fill(JourneyVisual.lime)
                            Image(systemName: "checkmark")
                                .font(.system(size: 10, weight: .black))
                                .foregroundColor(.black)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .frame(width: 22, height: 22)
                }
                .padding(.top, badge == nil ? 0 : 6)

                Text(price)
                    .font(.system(size: 22, weight: .black).monospacedDigit())
                    .foregroundColor(primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.top, 6)
                Text(period)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(secondaryText)
                Text(note)
                    .font(.caption2.bold())
                    .foregroundColor(readableAccent)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 140, alignment: .topLeading)
            .background(selected ? JourneyVisual.lime.opacity(0.12) : Theme.Colors.card)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(selected ? JourneyVisual.accentStrong : softBorder, lineWidth: selected ? 2 : 1)
            )
            .overlay(alignment: .topLeading) {
                if let badge {
                    Text(badge)
                        .font(.system(size: 9, weight: .black))
                        .foregroundColor(.black)
                        .lineLimit(1)
                        .padding(.horizontal, 9)
                        .frame(height: 20)
                        .background(JourneyVisual.lime)
                        .clipShape(Capsule())
                        .offset(x: 12, y: -10)
                }
            }
            .scaleEffect(selected || reduceMotion ? 1 : 0.985)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("subscription.plan.\(id)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// What happens after "Start": said plainly, because trust is what converts a trial.
    private var trialTimeline: some View {
        VStack(alignment: .leading, spacing: 0) {
            trialStep(icon: "lock.open.fill", title: "Сьогодні".localized, text: "Повний доступ до Plus · 0 %@".localized(with: "\(storeCurrencyCode)"), isLast: false)
            trialStep(icon: "calendar", title: "paywall.trial.after_days".localized(with: "\(selectedTrialDays ?? 0)"), text: "paywall.trial.then".localized(with: "\(selectedPrice ?? "")"), isLast: false)
            trialStep(icon: "hand.raised.fill", title: "Будь-коли".localized, text: "Скасування в налаштуваннях Apple ID".localized, isLast: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(JourneyVisual.lime.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(JourneyVisual.lime.opacity(0.3), lineWidth: 1))
        .padding(.horizontal, 22)
    }

    private func trialStep(icon: String, title: String, text: String, isLast: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.black)
                    .frame(width: 26, height: 26)
                    .background(JourneyVisual.lime)
                    .clipShape(Circle())
                if !isLast {
                    Rectangle()
                        .fill(JourneyVisual.lime.opacity(0.5))
                        .frame(width: 2, height: 18)
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(primaryText)
                Text(text)
                    .font(.caption)
                    .foregroundColor(secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 3)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var purchaseDetails: some View {
        VStack(spacing: 10) {
            Text("Підписка поновлюється автоматично. Скасувати можна будь-коли в налаштуваннях Apple ID.".localized)
                .font(.system(size: 11))
                .foregroundColor(secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 18) {
                trustItem("lock.fill", "Безпечна оплата".localized)
                trustItem("iphone.and.arrow.forward", "На всіх пристроях".localized)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 22)
    }

    private func trustItem(_ icon: String, _ title: String) -> some View {
        Label(title, systemImage: icon)
            .font(.system(size: 10, weight: .semibold))
            .foregroundColor(secondaryText)
    }

    // MARK: - Purchase

    private var stickyPurchaseButton: some View {
        VStack(spacing: 0) {
            // Content fades out under the button instead of being cut by a hard line.
            LinearGradient(colors: [pageBackground.opacity(0), pageBackground], startPoint: .top, endPoint: .bottom)
                .frame(height: 18)
                .allowsHitTesting(false)

            Group {
                if manager.productsUnavailable { retryButton } else { purchaseButton }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 8)
            .background(pageBackground)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private var purchaseButton: some View {
        // Until the App Store answers there is no price, so nothing to agree to yet.
        let isWaiting = manager.purchasingProductID != nil || selectedPrice == nil
        return Button {
            APIClient.logPaywall(eventType: "purchase_start", context: source.rawValue)
            Task { await purchase() }
        } label: {
            HStack(spacing: 12) {
                if isWaiting {
                    Spacer()
                    ProgressView().tint(.black)
                    Spacer()
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(selectedTrialDays.map { "paywall.trial.cta".localized(with: "\($0)") } ?? "Продовжити з Plus".localized)
                            .font(.headline)
                            .contentTransition(.opacity)
                        Text(hasSelectedFreeTrial ? "paywall.trial.then".localized(with: "\(selectedPrice ?? "")") : selectedPrice ?? "")
                            .font(.caption.weight(.semibold))
                            .opacity(0.72)
                            .contentTransition(.opacity)
                    }
                    Spacer()
                    Image(systemName: "arrow.right")
                        .font(.system(size: 16, weight: .bold))
                        .frame(width: 36, height: 36)
                        .background(Color.black.opacity(0.08))
                        .clipShape(Circle())
                }
            }
            .foregroundColor(.black)
            .padding(.leading, 20)
            .padding(.trailing, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(JourneyVisual.lime)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: JourneyVisual.lime.opacity(0.35), radius: 14, y: 4)
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .medium))
        .disabled(isWaiting)
        .accessibilityIdentifier("subscription.purchase")
    }

    /// Takes the place of the buy button (and its identifier) while the App Store has no plans for us.
    private var retryButton: some View {
        Button {
            Task { await reloadPlans() }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("paywall.unavailable.title".localized)
                        .font(.headline)
                        .multilineTextAlignment(.leading)
                    Text("common.retry".localized)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(secondaryText)
                }
                Spacer(minLength: 0)
                Group {
                    if manager.isLoading {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise").font(.system(size: 16, weight: .bold))
                    }
                }
                .frame(width: 36, height: 36)
            }
            .foregroundColor(primaryText)
            .padding(.leading, 20)
            .padding(.trailing, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(Theme.Colors.card)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(softBorder, lineWidth: 1))
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
        .disabled(manager.isLoading)
        .accessibilityIdentifier("subscription.purchase")
    }

    private func purchase() async {
        if await manager.purchase(productID: selectedProductID) {
            purchaseSucceeded = true
        } else {
            // Nil when the person cancelled: they know why nothing was bought.
            notice = manager.lastError
        }
    }

    private func restore() async {
        isRestoring = true
        defer { isRestoring = false }
        notice = await manager.restorePurchases() ? "paywall.restored".localized : manager.lastError
    }

    private func reloadPlans() async {
        await manager.load(force: true)
        if manager.productsUnavailable { notice = "paywall.unavailable.still".localized }
    }

    private var legalLinks: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(spacing: 20))
        return layout {
            Link(destination: URL(string: "https://www.sweezy.world/terms")!) {
                Text("Умови".localized).font(.subheadline).frame(minHeight: 44)
            }
            Link(destination: URL(string: "https://www.sweezy.world/privacy")!) {
                Text("Конфіденційність".localized).font(.subheadline)
                    .lineLimit(1).minimumScaleFactor(0.8).frame(minHeight: 44)
            }
            .accessibilityIdentifier("subscription.privacy")
            Button("paywall.offer_code".localized) { manager.presentOfferCodeRedemption() }
                .font(.subheadline)
                .frame(minHeight: 44)
                .accessibilityIdentifier("subscription.offerCode")
        }
        .foregroundColor(secondaryText)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 22)
    }

    private var yearlyPrice: String? { manager.displayPrice(for: SubscriptionManager.ProductID.yearly) }

    private var monthlyPrice: String? { manager.displayPrice(for: SubscriptionManager.ProductID.monthly) }

    /// The currency Apple charges in, which can differ from the country picked in the app.
    private var storeCurrencyCode: String {
        manager.products.first?.priceFormatStyle.currencyCode ?? selectedCountry.currencyCode
    }

    /// Days of free trial the person can still get on a product (nil if none or not eligible).
    private func trialDays(for productID: String) -> Int? {
        let eligible = productID == SubscriptionManager.ProductID.yearly ? manager.isYearlyTrialEligible : manager.isMonthlyTrialEligible
        guard eligible else { return nil }
        return manager.trialDays(for: productID)
    }

    private var selectedTrialDays: Int? { trialDays(for: selectedProductID) }

    private var hasSelectedFreeTrial: Bool { selectedTrialDays != nil }

    /// "−61%": how much the intro offer takes off the regular yearly price.
    private var yearlyIntroBadge: String? {
        guard manager.yearlyIntroPrice != nil,
              let offer = manager.yearlyIntroOffer,
              let yearly = manager.yearlyProduct, yearly.price > 0 else { return nil }
        let saving = (yearly.price - offer.price) / yearly.price * 100
        // NSDecimalNumber.intValue is unreliable for fractional decimals; go through Double.
        let percent = Int(NSDecimalNumber(decimal: saving).doubleValue.rounded(.down))
        return percent > 0 ? "paywall.yearly.save".localized(with: "\(percent)") : nil
    }

    private var yearlyBadge: String? {
        manager.yearlySavingsPercent.map { "paywall.yearly.save".localized(with: "\($0)") }
    }

    /// "49.90 CHF / рік" or "6.90 CHF / місяць" for the selected plan; nil until the App Store has a price.
    private var selectedPrice: String? {
        if selectedProductID == SubscriptionManager.ProductID.monthly {
            return monthlyPrice.map { "%@ / місяць".localized(with: "\($0)") }
        }
        guard let yearlyPrice else { return nil }
        if let intro = manager.yearlyIntroPrice {
            return "paywall.intro.cta_price".localized(with: "\(intro)", "\(yearlyPrice)")
        }
        return "%@ / рік".localized(with: "\(yearlyPrice)")
    }

    private var selectedCountry: ResidenceCountry {
        ResidenceCountry(rawValue: APIClient.countryCode) ?? .switzerland
    }
}

private struct PlusBenefit {
    let icon: String
    let title: String
    let text: String
    let swatch: JourneyCategorySwatch
}

struct SweezyPlusHomeCard: View {
    @StateObject private var manager = SubscriptionManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let country: ResidenceCountry
    let action: () -> Void

    /// A slim lime strip: what Plus is, the price, one arrow. The full pitch lives on the paywall.
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        Button(action: action) {
            HStack(spacing: 12) {
                SweezyCompanion(pose: .celebrate, size: 58)
                    .idleFloat(enabled: !reduceMotion)
                    .frame(width: 52, height: 58)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("PLUS")
                            .font(.system(size: 9, weight: .black))
                            .foregroundColor(JourneyVisual.lime)
                            .padding(.horizontal, 7)
                            .frame(height: 18)
                            .background(JourneyVisual.black, in: Capsule())
                        if let price = manager.displayPrice(for: SubscriptionManager.ProductID.monthly) {
                            Text("від %@ / місяць".localized(with: "\(price)"))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(.black.opacity(0.62))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                    }
                    Text("Більше можливостей з Plus".localized)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.black)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                Image(systemName: "arrow.right")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(JourneyVisual.lime)
                    .frame(width: 38, height: 38)
                    .background(JourneyVisual.black, in: Circle())
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LinearGradient(
                    colors: [JourneyVisual.lime, JourneyVisual.lime.opacity(0.7)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: shape
            )
            .contentShape(shape)
        }
        .buttonStyle(CardPressStyle())
        .accessibilityIdentifier("home.plusCard")
        .task { await manager.load() }
    }
}

struct CVPlusGateSheet: View {
    let freeActionsUsed: Int
    let openPlus: () -> Void
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            Capsule()
                .fill(Theme.Colors.adaptiveBorder)
                .frame(width: 42, height: 5)
                .frame(maxWidth: .infinity)

            HStack {
                Label("PLUS", systemImage: "star.fill")
                    .font(.system(size: 11, weight: .black))
                    .foregroundColor(.black)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(JourneyVisual.lime)
                    .clipShape(Capsule())
                Spacer()
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .foregroundColor(Theme.Colors.textPrimary)
                        .frame(width: 38, height: 38)
                        .background(Theme.Colors.adaptiveSurface)
                        .clipShape(Circle())
                }
            }

            Text("Продовжуй із\nSweezy Plus".localized)
                .font(.system(size: 34, weight: .bold, design: .default))
                .foregroundColor(Theme.Colors.textPrimary)

            Text("Без лімітів для твого CV".localized)
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(Theme.Colors.textSecondary)

            gateBenefit("sparkles", "AI-покращення тексту".localized)
            gateBenefit("globe", "cv.gate.translation".localized)
            gateBenefit("doc.richtext", "PDF без обмежень".localized)

            Label("%@ безкоштовні дії використано".localized(with: "\(freeActionsUsed)"), systemImage: "info.circle")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(Theme.Colors.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(Theme.Colors.adaptiveSurface)
                .clipShape(RoundedRectangle(cornerRadius: 12))

            Button(action: openPlus) {
                Label("Відкрити Plus".localized, systemImage: "arrow.right")
                    .labelStyle(.titleAndIcon)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(.black)
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
                    .background(JourneyVisual.lime)
                    .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
            }

            Button("Не зараз".localized, action: dismiss)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(Theme.Colors.textSecondary)
                .frame(maxWidth: .infinity)
        }
        .padding(22)
        .background(Theme.Colors.primaryBackground)
        .accessibilityIdentifier("cv.plusGate")
    }

    private func gateBenefit(_ icon: String, _ title: String) -> some View {
        Label(title, systemImage: icon)
            .font(.system(size: 15, weight: .bold))
            .foregroundColor(Theme.Colors.textPrimary)
            .symbolRenderingMode(.monochrome)
    }
}

#if DEBUG
#Preview {
    SubscriptionView()
}
#endif
