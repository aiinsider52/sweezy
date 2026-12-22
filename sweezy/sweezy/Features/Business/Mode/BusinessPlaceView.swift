import SwiftUI
import MapKit

/// "Where am I shown": the same business through a customer's eyes on the map, in the catalogue and on its page.
struct BusinessPlaceView: View {
    @EnvironmentObject private var store: BusinessModeStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true

    @State private var eye = 0
    @State private var card: BusinessSummary?
    @State private var showsPage = false
    @State private var editor: BusinessEditor?
    @State private var opened: BusinessCabinetPage?

    private var isApproved: Bool { store.stage == .approved }
    private var spot: CLLocationCoordinate2D? {
        guard let latitude = store.profile?.latitude, let longitude = store.profile?.longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var body: some View {
        BusinessPage {
            title.padding(.top, 14)
            BusinessSegments(titles: ["bm.place.map".localized, "bm.place.catalogue".localized, "bm.place.page".localized], selection: eye) { index, _ in eye = index }
                .padding(.top, 16)
                .businessRise(1)
            window.padding(.top, 12).businessRise(2)
            if isApproved {
                BusinessSecondaryButton(title: "bm.place.whole_page".localized, icon: "eye") { showsPage = true }
                    .padding(.top, 10)
                    .businessRise(3)
            }
            VStack(spacing: 0) { ForEach(places) { row($0) } }.padding(.top, 14).businessRise(4)
        }
        .fullScreenCover(isPresented: $showsPage) { BusinessClientPage() }
        .businessEditor($editor)
        .navigationDestination(item: $opened) { BusinessListPage(page: $0) }
        .task { await loadCard() }
    }

    private var title: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { heading }
            VStack(alignment: .leading, spacing: 2) { heading }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\((isApproved ? "bm.place.title1" : "bm.place.soon1").localized) \((isApproved ? "bm.place.title2" : "bm.place.soon2").localized)")
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var heading: some View {
        BusinessTitle(text: (isApproved ? "bm.place.title1" : "bm.place.soon1").localized, size: 36).fixedSize().businessRise()
        BusinessMark(text: (isApproved ? "bm.place.title2" : "bm.place.soon2").localized, size: 36).fixedSize()
    }

    /// The card as it stands in the catalogue right now; the page's own data until the server answers.
    private func loadCard() async {
        guard isApproved, let profile = store.profile else { return }
        var query = BusinessProAPI.DirectoryQuery()
        query.search = profile.displayName
        card = (try? await BusinessProAPI.directory(query))?.items.first { $0.userID == profile.userID }
    }

    // MARK: The window

    private var window: some View {
        ZStack {
            JourneyVisual.softSurface
            switch eye {
            case 0: map.transition(.opacity)
            case 1: catalogue.transition(.opacity)
            default: page.transition(.opacity)
            }
        }
        .frame(height: 268)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: eye)
    }

    @ViewBuilder private var map: some View {
        if let spot {
            Map(initialPosition: .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: spot.latitude + 0.0006, longitude: spot.longitude), latitudinalMeters: 700, longitudinalMeters: 700)), interactionModes: []) {
                Annotation("", coordinate: spot, anchor: .bottom) { BusinessMapPin(name: store.name, category: store.category) }
            }
            .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
            .mapControlVisibility(.hidden)
            .overlay { if festiveDecor && FestiveSeason.isSeasonNow { FestiveFlakes(moves: !reduceMotion).allowsHitTesting(false) } }
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("bm.place.map.accessibility".localized(with: store.name))
        } else {
            VStack(spacing: 14) {
                Image(systemName: "mappin.slash").font(.system(size: 34, weight: .semibold)).foregroundStyle(JourneyVisual.secondaryText)
                Text("bm.place.no_address".localized).font(.system(size: 17, weight: .bold)).foregroundStyle(JourneyVisual.primaryText).multilineTextAlignment(.center)
                BusinessChip(title: "bm.place.fix_address".localized, isOn: true) { editor = .profile }
            }
            .padding(24)
        }
    }

    private var catalogue: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("bm.place.catalogue.path".localized(with: store.category.title)).font(.system(size: 15)).foregroundStyle(JourneyVisual.secondaryText)
            if let summary = card ?? ownSummary { BusinessDirectoryCard(business: summary) { if isApproved { showsPage = true } } }
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(JourneyVisual.softBorder.opacity(0.55))
                .frame(maxHeight: .infinity)
                .padding(.bottom, -40)
                .accessibilityHidden(true)
        }
        .padding(16)
    }

    private var ownSummary: BusinessSummary? {
        guard let profile = store.profile else { return nil }
        return BusinessSummary(
            userID: profile.userID, kind: profile.businessKind.rawValue, displayName: profile.displayName, tagline: profile.tagline,
            category: profile.category, countryCode: profile.countryCode ?? APIClient.countryCode, subdivisionCode: profile.subdivisionCode ?? profile.canton,
            city: profile.city, languages: profile.languages, logoURL: profile.logoURL, coverURL: profile.coverURL,
            latitude: profile.latitude, longitude: profile.longitude, isVerified: profile.isVerified, averageRating: profile.averageRating,
            reviewCount: profile.reviewCount ?? 0, plan: profile.effectivePlan ?? "free", isSponsored: profile.isBoosted ?? false, topOfferLabel: nil
        )
    }

    private var page: some View {
        Button { if isApproved { showsPage = true } } label: {
            VStack(spacing: 0) {
                BusinessShopScene(name: store.name, category: store.category, address: store.profile?.address, lights: isApproved ? .lit : BusinessShopLights(sign: true), height: 182, shopWidth: 243)
                VStack(alignment: .leading, spacing: 3) {
                    Text(store.name).font(.system(size: 20, weight: .black)).foregroundStyle(JourneyVisual.primaryText).lineLimit(1)
                    Text([store.category.title, store.profile?.city ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")).font(.system(size: 15)).foregroundStyle(JourneyVisual.secondaryText)
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(JourneyVisual.pageBackground)
            }
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(JourneyVisual.softBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("bm.place.whole_page".localized)
    }

    // MARK: Where else

    private struct Place: Identifiable {
        let id: String
        let isOn: Bool
        let note: String
        var action = ""
        var open: () -> Void = {}
    }

    /// Guides suggest businesses of these trades next to the text (the server keeps the same list).
    static let guideTrades: Set<BusinessCategory> = [.translation, .legal, .finance, .moving, .repair, .cleaning, .health, .education, .it, .auto, .community, .events]

    private var places: [Place] {
        let hasListing = store.listings.contains { $0.status == .approved }
        let isPending = !isApproved
        let offers = store.growth.offers.filter(\.isActive).count
        let boosted = store.profile?.isBoosted == true
        return [
            Place(id: "map", isOn: isApproved && spot != nil, note: (spot == nil ? "bm.place.map.off" : isPending ? "bm.place.after_review" : "bm.place.map.on").localized, action: spot == nil ? "bm.place.fix".localized : "") { if spot == nil { editor = .profile } else { eye = 0 } },
            Place(id: "catalogue", isOn: isApproved, note: (isPending ? "bm.place.after_review" : "bm.place.catalogue.on").localized) { eye = 1 },
            Place(id: "listing", isOn: hasListing, note: (hasListing ? "bm.place.listing.on" : "bm.place.listing.off").localized, action: hasListing ? "" : "bm.place.add".localized) { editor = .listing },
            Place(id: "guides", isOn: isApproved && Self.guideTrades.contains(store.category), note: (Self.guideTrades.contains(store.category) ? (isPending ? "bm.place.after_review" : "bm.place.guides.on") : "bm.place.guides.off").localized),
            Place(id: "offers", isOn: offers > 0, note: (offers > 0 ? "bm.place.offers.on" : "bm.place.offers.off").localized, action: store.growth.tier == .free ? "bm.with_pro".localized : "") { opened = .offers },
            Place(id: "boost", isOn: boosted, note: (boosted ? "bm.place.boost.on" : "bm.place.boost.off").localized, action: "bm.place.terms".localized) { opened = .promotion }
        ]
    }

    private func row(_ place: Place) -> some View {
        Button(action: place.open) {
            HStack(spacing: 12) {
                Image(systemName: place.isOn ? "eye" : "eye.slash")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(place.isOn ? BusinessInk.ink : JourneyVisual.secondaryText)
                    .frame(width: 38, height: 38)
                    .background(place.isOn ? JourneyVisual.lime : JourneyVisual.softSurface, in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text("bm.place.row.\(place.id)".localized).font(.system(size: 17, weight: .heavy)).foregroundStyle(JourneyVisual.primaryText)
                    Text(place.note).font(.system(size: 15)).foregroundStyle(JourneyVisual.secondaryText).multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(place.action).font(.system(size: 15, weight: .bold)).foregroundStyle(JourneyVisual.accentText)
            }
            .padding(.vertical, 12)
            .frame(minHeight: 68)
            .overlay(alignment: .bottom) { BusinessHairline() }
            .contentShape(Rectangle())
        }
        .buttonStyle(CardPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityValue((place.isOn ? "bm.place.visible" : "bm.place.hidden").localized)
        .accessibilityIdentifier("business.place.\(place.id)")
    }
}

/// The shop as a pin that drops onto the map, with a ring going out around it.
struct BusinessMapPin: View {
    let name: String
    let category: BusinessCategory
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasLanded = false
    @State private var rings = false

    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .top) {
                BusinessPinShape().fill(BusinessInk.ink).frame(width: 64, height: 74)
                BusinessShop(name: name, category: category, width: 54).offset(y: 11)
            }
            .festiveSnow(cornerRadius: 18)
            .offset(y: hasLanded || reduceMotion ? 0 : -90)
            .opacity(hasLanded || reduceMotion ? 1 : 0)
            .background(alignment: .bottom) {
                Circle()
                    .fill(JourneyVisual.lime)
                    .frame(width: 60, height: 60)
                    .scaleEffect(rings ? 1.9 : 0.4)
                    .opacity(rings ? 0 : 0.7)
                    .offset(y: 30)
            }
            Text(name)
                .font(.system(size: 15, weight: .heavy))
                .lineLimit(1)
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 34)
                .background(BusinessInk.ink, in: Capsule())
                .businessPop(delay: 0.5)
        }
        .onAppear {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.58).delay(0.15)) { hasLanded = true }
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 1.9).repeatForever(autoreverses: false).delay(0.6)) { rings = true }
        }
    }
}

private struct BusinessPinShape: Shape {
    func path(in rect: CGRect) -> Path {
        let body = Path(roundedRect: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height - 12), cornerRadius: 20, style: .continuous)
        var tail = Path()
        tail.move(to: CGPoint(x: rect.midX - 11, y: rect.maxY - 13))
        tail.addQuadCurve(to: CGPoint(x: rect.midX, y: rect.maxY), control: CGPoint(x: rect.midX - 4, y: rect.maxY - 6))
        tail.addQuadCurve(to: CGPoint(x: rect.midX + 11, y: rect.maxY - 13), control: CGPoint(x: rect.midX + 4, y: rect.maxY - 6))
        tail.closeSubpath()
        return body.union(tail)
    }
}

/// The shop at night, as a cover.
struct BusinessShopScene: View {
    let name: String
    let category: BusinessCategory
    var address: String?
    var lights = BusinessShopLights.lit
    let height: CGFloat
    let shopWidth: CGFloat

    var body: some View {
        ZStack(alignment: .top) {
            BusinessInk.night
            BusinessNight(ground: height - 4)
            BusinessShop(name: name, category: category, address: address, lights: lights, door: lights == .lit ? .open : .plain, width: shopWidth)
                .offset(y: height - shopWidth * BusinessShop.ratio - 1)
        }
        .frame(height: height, alignment: .top)
        .frame(maxWidth: .infinity)
        .clipped()
        .accessibilityHidden(true)
    }
}

/// The public page exactly as customers get it, with a bar that says so.
struct BusinessClientPage: View {
    @EnvironmentObject private var store: BusinessModeStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        BusinessPageView(businessID: store.profile?.userID ?? "")
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack {
                    Label("bm.client.note".localized, systemImage: "eye")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                    Spacer()
                    Button("bm.done.button".localized) { dismiss() }
                        .font(.system(size: 15, weight: .heavy))
                        .foregroundStyle(BusinessInk.ink)
                        .padding(.horizontal, 18)
                        .frame(height: 44)
                        .background(JourneyVisual.lime, in: Capsule())
                        .accessibilityIdentifier("business.client.done")
                }
                .padding(.leading, 18)
                .padding(.trailing, 8)
                .frame(height: 60)
                .background(BusinessInk.card, in: Capsule())
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
            }
    }
}
