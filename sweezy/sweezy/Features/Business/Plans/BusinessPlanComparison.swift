import SwiftUI

/// What each plan really includes, taken from the limits the server applies (`PLAN_LIMITS`).
struct BusinessPlanComparison: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    private enum Value: Hashable {
        case text(String), yes, no, usual, higher, highest

        var spoken: String {
            switch self {
            case .text(let text): return text
            case .yes: return "business.plans.value.yes".localized
            case .no: return "business.plans.value.no".localized
            case .usual: return "business.plans.value.usual".localized
            case .higher: return "business.plans.value.higher".localized
            case .highest: return "business.plans.value.highest".localized
            }
        }

        var icon: String? {
            switch self {
            case .text: return nil
            case .yes: return "checkmark"
            case .no, .usual: return "minus"
            case .higher: return "chevron.up"
            case .highest: return "chevron.up.2"
            }
        }
    }

    private static let rows: [(key: String, values: [Value])] = [
        ("page", [.yes, .yes, .yes]),
        ("services", [.text("3"), .text("20"), .text("50")]),
        ("offers", [.no, .text("5"), .text("20")]),
        ("stats", [.text("7"), .text("90"), .text("365")]),
        ("priority", [.usual, .higher, .highest]),
        ("documents", [.no, .yes, .yes]),
        ("ai", [.no, .no, .yes]),
        ("replies", [.no, .no, .text("300")]),
        ("team", [.no, .no, .text("10")])
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("business.plans.compare".localized)
                .planFont(22, .black)
                .foregroundStyle(JourneyVisual.primaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                if !typeSize.isAccessibilitySize { heads }
                ForEach(Self.rows, id: \.key) { row in
                    BusinessHairline()
                    if typeSize.isAccessibilitySize { tall(row.key, row.values) } else { flat(row.key, row.values) }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            .businessCard()
        }
    }

    private var heads: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            ForEach(BusinessPlanTier.allCases) { tier in
                Text(tier.title).planFont(13, .black).foregroundStyle(JourneyVisual.primaryText).lineLimit(1).minimumScaleFactor(0.7).frame(width: 68)
            }
        }
        .padding(.vertical, 12)
        .accessibilityHidden(true)
    }

    private func flat(_ key: String, _ values: [Value]) -> some View {
        HStack(spacing: 0) {
            title(key).frame(maxWidth: .infinity, alignment: .leading)
            ForEach(values.indices, id: \.self) { cell(values[$0]).frame(width: 68) }
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(key, values))
    }

    /// Largest text: the plans stand below each other instead of in narrow columns.
    private func tall(_ key: String, _ values: [Value]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            title(key)
            ForEach(Array(zip(BusinessPlanTier.allCases, values)), id: \.0) { tier, value in
                HStack {
                    Text(tier.title).planFont(15).foregroundStyle(JourneyVisual.secondaryText)
                    Spacer(minLength: 12)
                    cell(value)
                }
            }
        }
        .padding(.vertical, 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(key, values))
    }

    private func title(_ key: String) -> some View {
        Text("business.plans.row.\(key)".localized).planFont(15, .medium).foregroundStyle(JourneyVisual.primaryText).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func cell(_ value: Value) -> some View {
        if let icon = value.icon {
            Image(systemName: icon).planFont(14, .black).foregroundStyle(icon == "minus" ? JourneyVisual.secondaryText.opacity(0.6) : JourneyVisual.accentText)
        } else {
            Text(value.spoken).planFont(16, .heavy).foregroundStyle(JourneyVisual.primaryText)
        }
    }

    private func spoken(_ key: String, _ values: [Value]) -> String {
        let parts = zip(BusinessPlanTier.allCases, values).map { "\($0.title): \($1.spoken)" }
        return "business.plans.row.\(key)".localized + ". " + parts.joined(separator: ", ")
    }
}
