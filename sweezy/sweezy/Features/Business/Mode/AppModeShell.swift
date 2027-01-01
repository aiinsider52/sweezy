import SwiftUI

/// The whole app in one of its two modes. The usual tabs and the business tabs never live at the same time;
/// a short full-screen moment covers the change.
struct AppModeShell: View {
    @EnvironmentObject private var sessionManager: SessionManager
    @StateObject private var store = BusinessModeStore()
    @ObservedObject private var links = DeepLinkService.shared

    private var account: String? { sessionManager.isAuthenticated ? KeychainStore.get("user_id") : nil }

    var body: some View {
        ZStack {
            if store.isBusiness {
                BusinessModeRoot()
            } else {
                MainTabView()
            }
            if let wipe = store.wipe {
                BusinessModeWipe(wipe: wipe)
                    .id(wipe.id)
                    .zIndex(1)
            }
        }
        .environmentObject(store)
        .onChange(of: sessionManager.isAuthenticated, initial: true) { store.follow(account: account) }
        .onReceive(NotificationCenter.default.publisher(for: .openDeepLinkDestination)) { output in
            guard let link = output.object as? DeepLink else { return }
            links.waiting = link
        }
        .onChange(of: links.waiting, initial: true) { _, link in
            if let link { open(link) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .switchTab)) { leaveBusiness(andPost: $0) }
    }

    private func open(_ link: DeepLink) {
        links.waiting = nil
        // When a push starts the app, the mode this account was left in has to be known before the link changes it.
        store.follow(account: account)
        switch link {
        case .business(let section, let id): openBusiness(section: section, bookingID: id)
        // A chat opens on top of either mode.
        case .chat: break
        case .chats where store.isBusiness && store.hasBusiness: store.tab = .inbox
        default:
            store.leaveQuietly()
            links.forTabs = link
        }
    }

    /// A tab of the usual app while the business side is open: change the mode first, then let the request through.
    private func leaveBusiness(andPost output: Notification) {
        guard store.isBusiness else { return }
        store.leaveQuietly()
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            NotificationCenter.default.post(output)
        }
    }

    private func openBusiness(section: String?, bookingID: String?) {
        if store.isBusiness {
            Task { await store.load() }
        } else {
            store.switchMode(toBusiness: true, from: .zero, animated: false)
        }
        store.openLeadID = nil
        store.openBookingID = bookingID
        store.openPage = section.flatMap { BusinessCabinetPage(rawValue: $0) }
        if store.openPage != nil { store.tab = .cabinet } else { store.tab = section == "calendar" ? .calendar : .today }
    }
}

// MARK: - The moment between the modes

/// A circle opens from the switch. On the way in the lights of the shop come on; on the way back it is quick and quiet.
private struct BusinessModeWipe: View {
    let wipe: BusinessModeStore.Wipe
    @EnvironmentObject private var store: BusinessModeStore
    @State private var reach: CGFloat = 0
    @State private var isGone = false
    @State private var textPhase = 0
    @State private var isHome = false

    private var time: Double { wipe.duration }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size, scale = min(size.width, 480) / 390
            Group {
                if wipe.toBusiness {
                    business(size: size, scale: scale, top: geometry.safeAreaInsets.top)
                } else {
                    personal
                }
            }
            .frame(width: size.width, height: size.height + geometry.safeAreaInsets.top + geometry.safeAreaInsets.bottom)
            .offset(y: -geometry.safeAreaInsets.top)
        }
        .background(wipe.toBusiness ? AnyShapeStyle(Color(red: 0.043, green: 0.047, blue: 0.04)) : AnyShapeStyle(JourneyVisual.softSurface))
        .ignoresSafeArea()
        .clipShape(BusinessCircleReveal(reach: reach, origin: wipe.origin))
        .ignoresSafeArea()
        .opacity(isGone ? 0 : 1)
        .task { await play() }
        .accessibilityHidden(true)
    }

    private func business(size: CGSize, scale: CGFloat, top: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            BusinessNight(ground: 356 * scale)
            BusinessShop(
                name: store.hasBusiness ? store.name : "bm.sample_name".localized,
                category: store.hasBusiness ? store.category : .beauty,
                address: store.profile?.address,
                door: .open,
                width: 360 * scale,
                ignites: true,
                pace: time * 0.36
            )
            // The shop travels to its place on the home page.
            .scaleEffect(isHome ? 297.0 / 360 : 1, anchor: .topLeading)
            .offset(x: isHome ? 4 * scale : 2 * scale, y: isHome ? top + 36 * scale : 112 * scale)
            words("bm.switch.business".localized, (store.isGuest ? "bm.invite.note" : "bm.switch.business_note").localized, isLight: true)
                .offset(x: 20, y: 398 * scale)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var personal: some View {
        words("bm.switch.personal".localized, "bm.switch.personal_note".localized, isLight: false)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func words(_ title: String, _ note: String, isLight: Bool) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(title)
                .font(.system(size: 50, weight: .black))
                .tracking(-1.5)
                .textCase(.uppercase)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(BusinessInk.ink)
                .padding(.horizontal, 12)
                .background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(note)
                .font(.system(size: 18))
                .foregroundStyle(isLight ? .white : JourneyVisual.primaryText)
        }
        .opacity(textPhase == 1 ? 1 : 0)
        .offset(y: textPhase == 0 ? 24 : textPhase == 1 ? 0 : -14)
        .padding(.trailing, 20)
    }

    private func play() async {
        func wait(until share: Double, since start: ContinuousClock.Instant) async {
            try? await Task.sleep(until: start + .seconds(time * share), clock: .continuous)
        }
        let start = ContinuousClock.now
        let isIn = wipe.toBusiness
        withAnimation(.timingCurve(0.4, 0, 0.2, 1, duration: time * (isIn ? 0.3 : 0.5))) { reach = 1 }
        await wait(until: isIn ? 0.18 : 0.1, since: start)
        withAnimation(.easeOut(duration: time * 0.18)) { textPhase = 1 }
        await wait(until: 0.58, since: start)
        if isIn && store.hasBusiness {
            withAnimation(.timingCurve(0.5, 0, 0.2, 1, duration: time * 0.24)) { isHome = true }
        }
        await wait(until: 0.7, since: start)
        withAnimation(.easeIn(duration: time * 0.12)) { textPhase = 2 }
        await wait(until: isIn ? 0.8 : 0.76, since: start)
        withAnimation(.easeOut(duration: time * 0.2)) { isGone = true }
    }
}

private struct BusinessCircleReveal: Shape {
    var reach: CGFloat
    let origin: CGPoint

    var animatableData: CGFloat {
        get { reach }
        set { reach = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let far = max(
            hypot(origin.x - rect.minX, origin.y - rect.minY), hypot(rect.maxX - origin.x, origin.y - rect.minY),
            hypot(origin.x - rect.minX, rect.maxY - origin.y), hypot(rect.maxX - origin.x, rect.maxY - origin.y)
        )
        let radius = far * reach
        return Path(ellipseIn: CGRect(x: origin.x - radius, y: origin.y - radius, width: radius * 2, height: radius * 2))
    }
}

// MARK: - The switch in the profile

/// "Особистий | Бізнес" with the shop above it. Without a business it is a calm invitation, not an advert.
struct BusinessModeCard: View {
    @EnvironmentObject private var store: BusinessModeStore
    @EnvironmentObject private var sessionManager: SessionManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 10) {
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(.system(size: 19, weight: .black))
                        .foregroundStyle(JourneyVisual.primaryText)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                    Text(note)
                        .font(.system(size: 15))
                        .foregroundStyle(JourneyVisual.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: 168, alignment: .leading)
                .padding(.leading, 4)
                .padding(.top, 6)
                BusinessShop(
                    name: store.hasBusiness ? store.name : "bm.sample_name".localized,
                    category: store.hasBusiness ? store.category : .beauty,
                    address: store.profile?.address,
                    lights: lights,
                    door: store.stage == .approved ? .open : .plain,
                    width: 158
                )
                .frame(maxWidth: .infinity, alignment: .trailing)
                .offset(y: -4)
            }
            .frame(height: 104, alignment: .top)
            BusinessModeSwitch(isBusiness: false)
        }
        .padding(.horizontal, 14)
        .padding(.top, 16)
        .padding(.bottom, 14)
        .background(JourneyVisual.pageBackground, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))
        .festiveSnow(cornerRadius: 26)
        .padding(.horizontal, 16)
        .task(id: sessionManager.isAuthenticated) { await store.peek() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("business.mode.card")
    }

    private var lights: BusinessShopLights {
        switch store.stage {
        case .approved: return .lit
        case .review, .rejected, .suspended: return BusinessShopLights(sign: true)
        default: return .off
        }
    }

    private var title: String { store.hasBusiness ? store.name : "bm.invite.title".localized }

    private var note: String {
        switch store.stage {
        case .none, .unknown: return "bm.invite.note".localized
        case .draft: return "bm.card.draft".localized
        case .review: return "bm.card.review".localized
        case .rejected: return "bm.card.rejected".localized
        case .suspended: return "bm.card.suspended".localized
        case .approved:
            let waiting = store.newLeads.count
            return waiting > 0 ? "bm.card.waiting".localized(with: "\(waiting)") : "bm.card.calm".localized
        }
    }
}

struct BusinessModeSwitch: View {
    let isBusiness: Bool
    @EnvironmentObject private var store: BusinessModeStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        BusinessSegments(
            titles: ["bm.switch.personal".localized, "bm.switch.business".localized],
            selection: isBusiness ? 1 : 0,
            limeAt: 1,
            identifiers: ["business.mode.personal", "business.mode.business"]
        ) { index, point in
            guard (index == 1) != isBusiness else { return }
            store.switchMode(toBusiness: index == 1, from: point, animated: !reduceMotion)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("bm.switch.label".localized)
    }
}
