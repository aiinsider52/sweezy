import SwiftUI

/// The policy in plain words: what matters first, the details below, the full text on the website.
struct PrivacyPolicyView: View {
    @Environment(\.openURL) private var openURL
    @State private var showsData = false

    /// The day the full policy on the website was last changed.
    private static let updated = DateComponents(calendar: Calendar(identifier: .gregorian), timeZone: TimeZone(identifier: "UTC"), year: 2026, month: 10, day: 23)

    private var updatedText: String {
        let format = DateFormatter()
        format.locale = AppLanguage.current.locale
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateStyle = .long
        return Self.updated.date.map(format.string) ?? ""
    }

    private let points: [LegalPoint] = [
        LegalPoint(id: "privacy.point.phone", icon: "iphone", swatch: JourneyCategoryPalette.lime),
        LegalPoint(id: "privacy.point.ai", icon: "sparkles", swatch: JourneyCategoryPalette.lilac),
        LegalPoint(id: "privacy.point.stats", icon: "chart.bar.fill", swatch: JourneyCategoryPalette.sky),
        LegalPoint(id: "privacy.point.pay", icon: "creditcard.fill", swatch: JourneyCategoryPalette.sand),
        LegalPoint(id: "privacy.point.sell", icon: "hand.raised.fill", swatch: JourneyCategoryPalette.coral)
    ]

    var body: some View {
        SettingsSheet(isCalm: true, hills: false, spacing: 30) {
            VStack(alignment: .leading, spacing: 10) {
                SettingsSheetTitle(text: "privacy.title".localized)
                Text("privacy.lead".localized(with: updatedText).replacingOccurrences(of: "..", with: "."))
                    .font(.system(size: 17, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            LegalPoints(points: points)
            LegalSection(title: "privacy.server.title", items: ["privacy.server.account", "privacy.server.content", "privacy.server.chat_media", "privacy.server.device", "privacy.server.boost"])
            LegalSection(title: "privacy.others.title", items: ["privacy.others.openai", "privacy.others.apple", "privacy.others.hosting"])
            LegalSection(title: "privacy.location.title", items: ["privacy.location.text"])
            VStack(alignment: .leading, spacing: 16) {
                LegalSection(title: "privacy.rights.title", items: ["privacy.rights.export", "privacy.rights.phone", "privacy.rights.account"])
                Button { showsData = true } label: {
                    PaperworkButtonLabel(title: "privacy.rights.button".localized)
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
                .accessibilityIdentifier("privacy.data")
            }
            contact
        }
        .sheet(isPresented: $showsData) { DataManagementView() }
    }

    private var contact: some View {
        LegalContactCard(title: "privacy.contact.title".localized, linkTitle: "privacy.full".localized,
                         write: { SupportContact.mailURL.map { openURL($0) } },
                         read: { openURL(URL(string: "https://www.sweezy.world/privacy")!) })
    }
}

enum SupportContact {
    static var email: String {
        let set = (Bundle.main.object(forInfoDictionaryKey: "SUPPORT_EMAIL") as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return set.isEmpty ? "support@sweezy.world" : set
    }

    static var mailURL: URL? {
        let subject = "Sweezy Support v\(Bundle.main.appVersion)"
        return URL(string: "mailto:\(email)?subject=\(subject.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")")
    }
}
