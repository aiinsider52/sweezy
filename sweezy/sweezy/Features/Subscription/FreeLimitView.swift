import SwiftUI

/// Stands where the paywall would be while nothing is for sale: says that the tries are used up, and nothing about buying.
struct FreeLimitView: View {
    let source: SubscriptionSource
    let close: () -> Void

    private var kind: String {
        switch source {
        case .cv, .letters, .careerKit, .interview, .jobs: return "tries"
        case .trainer: return "trainer"
        case .marketplace: return "listings"
        case .home, .profile, .people, .events, .discovery, .guides: return "other"
        }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                SweezyCompanionPicture(pose: .help).frame(height: 230).accessibilityHidden(true)
                Text("limit.\(kind).title".localized)
                    .font(.system(.title, design: .default, weight: .heavy))
                    .foregroundColor(JourneyVisual.primaryText)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("limit.title")
                Text("limit.\(kind).text".localized)
                    .font(.system(.body, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 460)
            .padding(.horizontal, 24)
            .padding(.vertical, 40)
            .containerRelativeFrame(.horizontal)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            Button(action: close) {
                Text("limit.close".localized)
                    .font(.system(.headline, weight: .heavy))
                    .foregroundColor(.black)
                    .frame(maxWidth: 460, minHeight: 56)
                    .background(JourneyVisual.lime, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
            .padding(.horizontal, 20)
            .padding(.bottom, 10)
            .accessibilityIdentifier("limit.close")
        }
        .background(JourneyPageBackground(garland: false, isCalm: true, hills: false))
    }
}
