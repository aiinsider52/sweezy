import SwiftUI

/// What Sweezy is, how much is in it, and a way into each part.
struct AboutView: View {
    @EnvironmentObject private var appContainer: AppContainer
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var showsPrivacy = false
    @State private var showsTerms = false

    private struct Part: Identifiable {
        let id: String
        let icon: String
        let swatch: JourneyCategorySwatch
        let link: DeepLink
        var title: String { "about.part.\(id)".localized }
    }

    private let parts = [
        Part(id: "map", icon: "map.fill", swatch: JourneyCategoryPalette.teal, link: .map(filter: nil)),
        Part(id: "cv", icon: "doc.text.fill", swatch: JourneyCategoryPalette.sky, link: .cvBuilder),
        Part(id: "deadlines", icon: "calendar.badge.clock", swatch: JourneyCategoryPalette.coral, link: .deadlines),
        Part(id: "calculator", icon: "plus.forwardslash.minus", swatch: JourneyCategoryPalette.sand, link: .calculator),
        Part(id: "events", icon: "ticket.fill", swatch: JourneyCategoryPalette.lilac, link: .events),
        Part(id: "appointments", icon: "person.2.wave.2.fill", swatch: JourneyCategoryPalette.lime, link: .appointments)
    ]

    var body: some View {
        SettingsSheet(hills: false) {
            hero
            if !numbers.isEmpty { SettingsNumbers(items: numbers) }
            VStack(alignment: .leading, spacing: 14) {
                SettingsGroupTitle(text: "about.inside".localized)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(Array(parts.enumerated()), id: \.element.id) { order, part in
                        tile(part).paperworkRises(order, after: 0.12)
                    }
                }
            }
            SettingsPanel {
                Button { openURL(URL(string: "https://www.sweezy.world")!) } label: {
                    SettingsActionRow(icon: "globe", swatch: JourneyCategoryPalette.sky, title: "sweezy.world", mark: "arrow.up.right")
                }
                SettingsPanelDivider()
                Button { showsPrivacy = true } label: {
                    SettingsActionRow(icon: "hand.raised.fill", swatch: JourneyCategoryPalette.graphite, title: "privacy.title".localized)
                }
                .accessibilityIdentifier("about.privacy")
                SettingsPanelDivider()
                Button { showsTerms = true } label: {
                    SettingsActionRow(icon: "text.book.closed.fill", swatch: JourneyCategoryPalette.sand, title: "legal.terms.title".localized)
                }
            }
            .buttonStyle(.plain)
            Text("about.footer".localized(with: Bundle.main.appVersion))
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(JourneyVisual.secondaryText)
                .frame(maxWidth: .infinity)
        }
        .sheet(isPresented: $showsPrivacy) { PrivacyPolicyView() }
        .sheet(isPresented: $showsTerms) { TermsOfUseView() }
    }

    // MARK: Hero

    private var hero: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(verbatim: "Sweezy")
                        .font(.system(size: 44, weight: .heavy))
                        .tracking(-1.4)
                        .foregroundColor(.black)
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(Color.white).frame(width: 11, height: 11)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: "Sweezy"))
                .accessibilityAddTraits(.isHeader)
                Text("about.tagline".localized)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(PaperworkStyle.limeSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 190, alignment: .leading)
                Spacer(minLength: 10)
                HStack(spacing: -10) {
                    ForEach([RoundFlag.Flag.switzerland, .germany, .austria], id: \.self) { flag in
                        RoundFlag(flag: flag, size: 44).overlay { Circle().strokeBorder(JourneyVisual.lime, lineWidth: 3) }
                    }
                }
            }
            .padding(22)
            .frame(maxWidth: .infinity, minHeight: 268, alignment: .leading)
            PaperworkMascot(pose: .welcome, size: 188).offset(x: 10).paperworkPops(after: 0.15)
        }
        .background(JourneyVisual.lime)
        .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
        .festiveSnow(cornerRadius: 34)
        .padding(.top, 58)
    }

    // MARK: Numbers

    /// The same lists the guide tab shows for this country and language. A title that is there twice counts once.
    private var numbers: [SettingsNumber] {
        let content = appContainer.contentService
        let language = appContainer.currentLocale.identifier
        return [
            SettingsNumber(title: "about.count.guides".localized, value: Set(content.getGuidesForLocale(language).map(\.title)).count),
            SettingsNumber(title: "about.count.places".localized, value: content.places.count),
            SettingsNumber(title: "about.count.checklists".localized, value: Set(content.getChecklistsForLocale(language).map(\.title)).count)
        ].filter { $0.value > 0 }
    }

    // MARK: Parts

    private func tile(_ part: Part) -> some View {
        Button { open(part.link) } label: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    JourneyCategoryIcon(symbol: part.icon, swatch: part.swatch, size: 46)
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(JourneyVisual.secondaryText)
                }
                Text(part.title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .padding(16)
            .settingsTile()
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.96, hapticStyle: .light))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(part.title)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("about.part.\(part.id)")
    }

    /// The part opens on its own tab, so this page has to be gone first.
    private func open(_ link: DeepLink) {
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(550))
            DeepLinkService.shared.navigate(to: link)
        }
    }
}
