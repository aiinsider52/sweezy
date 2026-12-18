import SwiftUI

/// A service worth knowing about: an official comparison tool, a transport pass, later partner offers.
/// The list ships with the app and can be replaced from https://www.sweezy.world/app/offers.json,
/// so partner links can change without an app release. Partner links are always labelled.
struct UsefulService: Codable, Hashable, Identifiable {
    let id: String
    /// "CH", "DE", "AT" or "ALL".
    let country: String
    let category: String
    let title: [String: String]
    let subtitle: [String: String]
    let url: URL
    /// True when Sweezy may earn a commission; shown to the user.
    let isPartner: Bool

    enum CodingKeys: String, CodingKey {
        case id, country, category, title, subtitle, url
        case isPartner = "is_partner"
    }

    func localized(_ values: [String: String]) -> String {
        values[AppLanguage.current.rawValue] ?? values["en"] ?? values.values.first ?? ""
    }

    var icon: String {
        switch category {
        case "insurance": return "cross.case.fill"
        case "transport": return "tram.fill"
        case "banking": return "creditcard.fill"
        case "transfer": return "arrow.left.arrow.right.circle.fill"
        case "phone": return "simcard.fill"
        default: return "star.fill"
        }
    }

    func applies(to country: ResidenceCountry) -> Bool {
        self.country == "ALL" || self.country == country.rawValue
    }
}

struct UsefulServicesFeed: Codable {
    let version: Int
    let services: [UsefulService]
}

@MainActor
final class UsefulServicesStore: ObservableObject {
    static let shared = UsefulServicesStore()
    static let remoteURL = URL(string: "https://www.sweezy.world/app/offers.json")!
    private static let cacheKey = "useful_services.cache"

    @Published private(set) var services: [UsefulService]

    init(defaults: UserDefaults = .standard) {
        if let data = defaults.data(forKey: Self.cacheKey), let feed = Self.decode(data) {
            services = feed.services
        } else {
            services = Self.bundled
        }
    }

    /// Accepts only a well-formed feed with https links; anything else keeps the current list.
    static func decode(_ data: Data) -> UsefulServicesFeed? {
        guard let feed = try? JSONDecoder().decode(UsefulServicesFeed.self, from: data),
              !feed.services.isEmpty,
              feed.services.allSatisfy({ $0.url.scheme == "https" }) else { return nil }
        return feed
    }

    func refresh(session: URLSession = .shared, defaults: UserDefaults = .standard) async {
        var request = URLRequest(url: Self.remoteURL, cachePolicy: .reloadRevalidatingCacheData, timeoutInterval: 10)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let feed = Self.decode(data) else { return }
        services = feed.services
        defaults.set(data, forKey: Self.cacheKey)
    }

    func services(for country: ResidenceCountry) -> [UsefulService] {
        services.filter { $0.applies(to: country) }
    }

    static let bundled: [UsefulService] = [
        UsefulService(
            id: "ch-priminfo", country: "CH", category: "insurance",
            title: ["uk": "Порівняти медстраховку", "en": "Compare health insurance", "de": "Krankenkassen vergleichen"],
            subtitle: ["uk": "Офіційний калькулятор премій priminfo.admin.ch: ціни всіх кас для вашої громади.", "en": "Official premium calculator priminfo.admin.ch: every insurer's price for your area.", "de": "Offizieller Prämienrechner priminfo.admin.ch: alle Kassen für Ihre Region."],
            url: URL(string: "https://www.priminfo.admin.ch/en/praemien")!, isPartner: false
        ),
        UsefulService(
            id: "ch-premium-reduction", country: "CH", category: "insurance",
            title: ["uk": "Знижка на страховку", "en": "Premium reduction", "de": "Prämienverbilligung"],
            subtitle: ["uk": "Кантон може частково оплачувати страховку за невисокого доходу.", "en": "Your canton may pay part of the premium on a lower income.", "de": "Der Kanton übernimmt bei tiefem Einkommen einen Teil der Prämie."],
            url: URL(string: "https://www.ch.ch/en/health/health-insurance/health-insurance-costs/")!, isPartner: false
        ),
        UsefulService(
            id: "de-gkv-list", country: "DE", category: "insurance",
            title: ["uk": "Список лікарняних кас", "en": "List of health insurers", "de": "Liste der Krankenkassen"],
            subtitle: ["uk": "Усі державні каси Німеччини й додаткові внески від GKV-Spitzenverband.", "en": "All statutory insurers in Germany and their extra contribution, from the GKV-Spitzenverband.", "de": "Alle gesetzlichen Kassen und Zusatzbeiträge vom GKV-Spitzenverband."],
            url: URL(string: "https://www.gkv-spitzenverband.de/service/krankenkassenliste/krankenkassen.jsp")!, isPartner: false
        ),
        UsefulService(
            id: "de-deutschlandticket", country: "DE", category: "transport",
            title: ["uk": "Deutschlandticket", "en": "Deutschlandticket", "de": "Deutschlandticket"],
            subtitle: ["uk": "Один місячний квиток на весь місцевий транспорт Німеччини.", "en": "One monthly ticket for all local transport in Germany.", "de": "Ein Monatsticket für den gesamten Nahverkehr."],
            url: URL(string: "https://www.bahn.de/angebot/regio/deutschland-ticket")!, isPartner: false
        ),
        UsefulService(
            id: "at-klimaticket", country: "AT", category: "transport",
            title: ["uk": "KlimaTicket", "en": "KlimaTicket", "de": "KlimaTicket"],
            subtitle: ["uk": "Річний квиток на громадський транспорт Австрії або вашої землі.", "en": "Annual ticket for public transport in Austria or your state.", "de": "Jahresticket für Öffis in Österreich oder Ihrem Bundesland."],
            url: URL(string: "https://www.klimaticket.at/en/")!, isPartner: false
        ),
        UsefulService(
            id: "at-oegk", country: "AT", category: "insurance",
            title: ["uk": "ÖGK — медичне страхування", "en": "ÖGK health insurance", "de": "ÖGK Gesundheitskasse"],
            subtitle: ["uk": "Державна каса: e-card, лікарі за договором, контакти відділень.", "en": "Public insurer: e-card, contracted doctors, branch contacts.", "de": "e-card, Vertragsärzte und Kontakte der Landesstellen."],
            url: URL(string: "https://www.gesundheitskasse.at")!, isPartner: false
        ),
    ]
}

struct UsefulServicesView: View {
    let country: ResidenceCountry
    @EnvironmentObject private var appContainer: AppContainer
    @ObservedObject private var store = UsefulServicesStore.shared
    @Environment(\.openURL) private var openURL

    var body: some View {
        ZStack {
            JourneyVisual.pageBackground.ignoresSafeArea()
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 6) {
                    EditorialKicker(text: "services.kicker".localized)
                    Text("services.title".localized)
                        .font(Editorial.display(30))
                        .foregroundColor(JourneyVisual.primaryText)
                    Text("services.subtitle".localized)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(JourneyVisual.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 6)

                    let list = store.services(for: country)
                    VStack(spacing: 0) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { index, service in
                            Button { open(service) } label: {
                                EditorialRow(
                                    icon: service.icon,
                                    title: service.localized(service.title),
                                    subtitle: service.localized(service.subtitle),
                                    badge: service.isPartner ? "services.partner".localized : nil,
                                    showsDivider: index < list.count - 1
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("services.row.\(service.id)")
                        }
                    }

                    if list.contains(where: \.isPartner) {
                    Text("services.disclosure".localized)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(JourneyVisual.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)
                    }
                }
                .padding(.horizontal, Editorial.pagePadding)
                .padding(.top, 8)
                .padding(.bottom, 128)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("services.screen")
        .task { await store.refresh() }
    }

    private func open(_ service: UsefulService) {
        appContainer.telemetry.track(.partnerOfferOpened, source: "useful_services", meta: [
            "service": service.id,
            "country": country.rawValue,
            "partner": String(service.isPartner),
        ])
        openURL(service.url)
    }
}
