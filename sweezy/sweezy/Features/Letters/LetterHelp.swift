import SwiftUI

/// "What helps now" under an explained letter: a tool the app already has, chosen by the kind of letter and the country.
enum LetterHelp: Hashable, Identifiable {
    case advice(ResidenceCountry), office(String), status, taxHelper, moreTime, insurance, practise(TrainerScene)

    var id: Self { self }

    /// A court, or a decision for which the explainer named a lawyer: time and free advice matter most.
    static func isLegal(_ explanation: LetterExplanation) -> Bool {
        explanation.kind == .court || (explanation.kind != .other && explanation.specialist == "legal")
    }

    /// Up to three. Nothing for a letter the explainer could not place, because a wrong tool is worse than none.
    static func cards(for explanation: LetterExplanation, country: ResidenceCountry, hasTimeLetter: Bool = true) -> [LetterHelp] {
        guard let help = help(for: explanation.kind, country: country, hasTimeLetter: hasTimeLetter) else { return [] }
        let first = isLegal(explanation) ? [LetterHelp.advice(country)] + help.tools : help.tools
        return Array(first.prefix(2)) + [.practise(help.scene)]
    }

    private static func help(for kind: LetterCategory, country: ResidenceCountry, hasTimeLetter: Bool) -> (tools: [LetterHelp], scene: TrainerScene)? {
        switch kind {
        case .migration: return ([.office(migrationOffice(country)), .status], .office)
        case .municipality: return ([.office(residentsOffice(country))], .office)
        case .tax: return (hasTimeLetter ? [.taxHelper, .moreTime] : [.taxHelper], .office)
        case .insurance: return (country == .switzerland ? [.insurance] : [], .phone)
        case .work: return ([], .work)
        case .housing: return ([], .landlord)
        case .school: return ([], .school)
        case .bank, .court: return ([], .phone)
        case .other: return nil
        }
    }

    private static func migrationOffice(_ country: ResidenceCountry) -> String {
        switch country {
        case .switzerland: return "ch-migration-office"
        case .germany: return "de-auslaenderbehoerde"
        case .austria: return "at-residence"
        }
    }

    private static func residentsOffice(_ country: ResidenceCountry) -> String {
        switch country {
        case .switzerland: return "ch-residents-office"
        case .germany: return "de-buergeramt"
        case .austria: return "at-meldeamt"
        }
    }

    /// Official lists of places that give legal advice for free or nearly so.
    static func adviceURL(_ country: ResidenceCountry) -> URL {
        switch country {
        case .switzerland: return URL(string: "https://www.fluechtlingshilfe.ch/hilfe-fuer-schutzsuchende/rechtsschutz")!
        case .germany: return URL(string: "https://service.justiz.de/beratungshilfe")!
        case .austria: return URL(string: "https://www.oesterreich.gv.at/de/themen/gesetze_und_recht/buergerservice_rechtsauskuenfte/Seite.980300")!
        }
    }

    static func timeLetter(_ country: ResidenceCountry) -> PaperworkLetter {
        switch country {
        case .switzerland: return .taxExtension
        case .germany: return .taxExtensionGermany
        case .austria: return .taxExtensionAustria
        }
    }

    var icon: String {
        switch self {
        case .advice: return "person.badge.shield.checkmark.fill"
        case .office(let id): return Self.office(id)?.icon ?? "building.columns.fill"
        case .status: return "calendar.badge.clock"
        case .taxHelper: return "percent"
        case .moreTime: return "clock.arrow.circlepath"
        case .insurance: return "cross.case.fill"
        case .practise: return "bubble.left.and.bubble.right.fill"
        }
    }

    var title: String {
        switch self {
        case .advice: return "letters.help.advice.title".localized
        case .office: return "letters.help.office.title".localized
        case .status: return "letters.help.status.title".localized
        case .taxHelper: return "letters.help.tax.title".localized
        case .moreTime: return "letters.help.time.title".localized
        case .insurance: return "letters.help.insurance.title".localized
        case .practise: return "letters.help.practise.title".localized
        }
    }

    var text: String {
        switch self {
        case .advice(let country): return "letters.help.advice.\(country.rawValue.lowercased())".localized
        case .office(let id): return "letters.help.office.text".localized(with: Self.office(id)?.nativeName ?? "")
        case .status: return "letters.help.status.text".localized
        case .taxHelper: return "letters.help.tax.text".localized
        case .moreTime: return "letters.help.time.text".localized
        case .insurance: return "letters.help.insurance.text".localized
        case .practise: return "letters.help.practise.text".localized
        }
    }

    var identifier: String {
        switch self {
        case .advice: return "letters.help.advice"
        case .office: return "letters.help.office"
        case .status: return "letters.help.status"
        case .taxHelper: return "letters.help.tax"
        case .moreTime: return "letters.help.time"
        case .insurance: return "letters.help.insurance"
        case .practise: return "letters.help.practise"
        }
    }

    static func office(_ id: String) -> OfficeGuide? { OfficeVisitCatalog.all.first { $0.id == id } }
}

struct LetterHelpSection: View {
    let cards: [LetterHelp]
    let open: (LetterHelp) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("letters.help.title".localized)
                .font(.title3.weight(.heavy))
                .foregroundStyle(JourneyVisual.primaryText)
                .accessibilityAddTraits(.isHeader)
            ForEach(cards) { card in
                Button { open(card) } label: { row(card) }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
                    .accessibilityIdentifier(card.identifier)
            }
        }
    }

    private func row(_ card: LetterHelp) -> some View {
        HStack(spacing: 13) {
            Image(systemName: card.icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.black)
                .frame(width: 44, height: 44)
                .background(JourneyVisual.lime, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(card.title).font(.body.weight(.bold)).foregroundStyle(JourneyVisual.primaryText)
                Text(card.text).font(.subheadline.weight(.medium)).foregroundStyle(JourneyVisual.secondaryText)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Image(systemName: opensBrowser(card) ? "arrow.up.right" : "chevron.right")
                .font(.footnote.weight(.bold))
                .foregroundStyle(JourneyVisual.secondaryText)
                .accessibilityHidden(true)
        }
        .padding(14)
        .contentShape(Rectangle())
        .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(JourneyVisual.softBorder))
        .accessibilityElement(children: .combine)
    }

    private func opensBrowser(_ card: LetterHelp) -> Bool {
        if case .advice = card { return true }
        return false
    }
}
