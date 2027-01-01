import SwiftUI

struct TermsOfUseView: View {
    @Environment(\.openURL) private var openURL

    private let points: [LegalPoint] = [
        LegalPoint(id: "terms.point.info", icon: "book.fill", swatch: JourneyCategoryPalette.sky),
        LegalPoint(id: "terms.point.use", icon: "checkmark.seal.fill", swatch: JourneyCategoryPalette.lime),
        LegalPoint(id: "terms.point.plus", icon: "star.fill", swatch: JourneyCategoryPalette.sand)
    ].filter { Sales.isOpen || $0.id != "terms.point.plus" }

    var body: some View {
        SettingsSheet(isCalm: true, hills: false, spacing: 30) {
            SettingsSheetTitle(text: "legal.terms.title".localized)
            LegalPoints(points: points)
            LegalContactCard(title: "terms.contact.title".localized, linkTitle: "terms.full".localized,
                             write: { SupportContact.mailURL.map { openURL($0) } },
                             read: { openURL(URL(string: "https://www.sweezy.world/terms")!) })
        }
    }
}

/// One thing worth knowing. Its texts are `<id>.title` and `<id>.text`.
struct LegalPoint: Identifiable {
    let id: String
    let icon: String
    let swatch: JourneyCategorySwatch
}

struct LegalPoints: View {
    let points: [LegalPoint]

    var body: some View {
        VStack(spacing: 10) {
            ForEach(Array(points.enumerated()), id: \.element.id) { order, point in
                HStack(alignment: .top, spacing: 14) {
                    JourneyCategoryIcon(symbol: point.icon, swatch: point.swatch, size: 46)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(point.id).title".localized)
                            .font(.system(size: 18, weight: .heavy))
                            .tracking(-0.3)
                            .foregroundColor(JourneyVisual.primaryText)
                        Text("\(point.id).text".localized)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundColor(JourneyVisual.secondaryText)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(16)
                .settingsTile()
                .accessibilityElement(children: .combine)
                .paperworkRises(order)
            }
        }
    }
}

/// A heading with short lines below it, set for reading.
struct LegalSection: View {
    let title: String
    let items: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsGroupTitle(text: title.localized)
            ForEach(items, id: \.self) { item in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    if items.count > 1 {
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(JourneyVisual.lime)
                            .overlay { RoundedRectangle(cornerRadius: 2.5, style: .continuous).strokeBorder(Color.black.opacity(0.18), lineWidth: 1) }
                            .frame(width: 10, height: 10)
                            .accessibilityHidden(true)
                    }
                    Text(item.localized)
                        .font(.system(size: 17, weight: .regular))
                        .lineSpacing(3)
                        .foregroundColor(JourneyVisual.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct LegalContactCard: View {
    let title: String
    let linkTitle: String
    let write: () -> Void
    let read: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(Editorial.display(24))
                    .tracking(-0.6)
                    .foregroundColor(.black)
                Text(verbatim: SupportContact.email)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(PaperworkStyle.limeSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button(action: write) {
                    Text("legal.write".localized)
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(Color.black, in: Capsule())
                }
                Button(action: read) {
                    HStack(spacing: 6) {
                        Text(linkTitle)
                        Image(systemName: "arrow.up.right").font(.system(size: 13, weight: .heavy))
                    }
                    .foregroundColor(.black)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .overlay { Capsule().strokeBorder(Color.black, lineWidth: 2) }
                    .contentShape(Capsule())
                }
            }
            .font(.system(size: 16, weight: .heavy))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
        }
        .padding(20)
        .background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
    }
}
