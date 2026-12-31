import SwiftUI

extension GuideCategory {
    /// Illustrations that fit the topic. Guides of one category rotate through them,
    /// so a list of six banking guides doesn't show the same picture six times.
    /// First entries differ between categories, so neighbouring topics start apart,
    /// and a picture belongs to two categories at most.
    var coverPool: [String] {
        switch self {
        case .documents:
            return ["story-documents", "journey-tool-documents", "journey-place-government", "business-cover-translation", "story-plan-complete", "story-registration", "journey-tool-deadlines", "story-password"]
        case .legal:
            return ["scene-lawyer", "business-cover-legal", "journey-market-consultant", "journey-place-government", "story-documents", "business-cover-translation", "journey-tool-documents"]
        case .housing:
            return ["scene-flat", "story-housing", "journey-place-housing", "business-cover-moving", "marketplace-service-moving", "business-cover-cleaning", "business-cover-repair"]
        case .insurance:
            return ["business-cover-finance", "marketplace-service-family", "scene-phone", "business-cover-legal", "business-cover-auto", "journey-market-consultant", "scene-reception", "scene-money"]
        case .healthcare:
            return ["scene-reception", "journey-place-healthcare", "business-cover-health", "scene-healthday", "marketplace-service-family", "story-chat", "scene-run"]
        case .work:
            return ["story-jobs", "scene-workshop", "journey-place-employment", "scene-jobfair", "journey-tool-cv", "journey-tool-jobs", "business-cover-it", "scene-application"]
        case .finance:
            return ["scene-money", "business-cover-retail", "marketplace-service-business", "scene-bakery", "business-cover-other", "journey-tool-ask", "business-cover-finance"]
        case .banking:
            return ["marketplace-service-business", "journey-tool-ask", "business-cover-it", "story-password", "business-cover-other", "scene-application", "scene-flat"]
        case .education:
            return ["journey-place-education", "business-cover-education", "scene-langcafe", "story-language", "journey-tool-cv", "scene-workshop", "story-profile", "business-cover-community"]
        case .integration:
            return ["story-find-people", "story-events", "journey-place-community", "story-language", "scene-langcafe", "story-chat", "business-cover-community"]
        case .emergency:
            return ["journey-place-healthcare", "scene-phone", "business-cover-health", "scene-healthday", "journey-tool-deadlines", "story-registration", "scene-lawyer"]
        case .transport:
            return ["scene-train", "business-cover-auto", "journey-tool-my-plan", "story-login", "business-cover-moving", "marketplace-service-moving", "journey-place-housing"]
        case .lifestyle:
            return ["business-cover-food", "scene-run", "scene-bakery", "business-cover-events", "business-cover-beauty", "story-events", "journey-place-community"]
        }
    }
}

extension Guide {
    /// Picture from the category pool, assigned in turn by `GuideCovers` so that
    /// neighbours in a category never repeat. Hash fallback for guides not indexed yet.
    var coverAsset: String {
        if let assigned = GuideCovers.assigned[id] { return assigned }
        let pool = category.coverPool
        var seed = 5381
        for scalar in id.uuidString.unicodeScalars { seed = (seed &* 33 &+ Int(scalar.value)) & 0x7fffffff }
        return pool[seed % pool.count]
    }

    var coverURL: URL? {
        guard let heroImage, heroImage.hasPrefix("http") else { return nil }
        return URL(string: heroImage)
    }
}

/// Rotates each category's cover pool over its guides (per language, in list order: by priority),
/// so the same guide keeps its picture in the list, the featured card and the article.
enum GuideCovers {
    /// Written only from ContentService on the main actor.
    nonisolated(unsafe) private(set) static var assigned: [UUID: String] = [:]

    static func index(_ guides: [Guide]) {
        var result: [UUID: String] = [:]
        let groups = Dictionary(grouping: guides) { "\($0.category.rawValue)|\($0.language ?? "")" }
        for group in groups.values {
            for (offset, guide) in group.sorted(by: { $0.priority > $1.priority }).enumerated() {
                let pool = guide.category.coverPool
                result[guide.id] = pool[offset % pool.count]
            }
        }
        assigned = result
    }
}

/// Compact three-way switch between guides, tools and checklists.
struct JourneyWorkspaceSwitcher<Item: Hashable>: View {
    let items: [Item]
    @Binding var selection: Item
    let title: (Item) -> String
    let icon: (Item) -> String
    @Namespace private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 4) {
            ForEach(items, id: \.self) { item in
                let selected = item == selection
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.82)) {
                        selection = item
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: icon(item)).font(.system(size: 12, weight: .bold))
                        Text(title(item))
                            .font(.system(size: 13, weight: .bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .foregroundColor(selected ? .black : JourneyVisual.secondaryText)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background {
                        if selected {
                            Capsule()
                                .fill(JourneyVisual.lime)
                                .matchedGeometryEffect(id: "workspace", in: namespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Theme.Colors.card, in: Capsule())
        .overlay(Capsule().stroke(JourneyVisual.softBorder, lineWidth: 1))
    }
}

/// Editorial cover for the guide worth reading first.
struct JourneyGuideFeatureCard: View {
    let guide: Guide
    var isFirst = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                Color.clear
                    .frame(height: 236)
                    .overlay {
                        JourneyRemoteImage(url: guide.coverURL, fallbackAsset: guide.coverAsset)
                    }
                    .cropped()

                LinearGradient(
                    colors: [.black.opacity(0), .black.opacity(0.25), .black.opacity(0.82)],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        if isFirst {
                            Text("journey.directory.featured".localized.uppercased())
                                .font(.system(size: 10, weight: .black))
                                .tracking(1.2)
                                .foregroundColor(.black)
                                .padding(.horizontal, 9)
                                .frame(height: 22)
                                .background(JourneyVisual.lime, in: Capsule())
                        }
                        Label(guide.category.localizedName, systemImage: guide.category.iconName)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 9)
                            .frame(height: 22)
                            .background(.white.opacity(0.18), in: Capsule())
                    }

                    Text(guide.title)
                        .font(.system(size: 23, weight: .bold))
                        .foregroundColor(.white)
                        .multilineTextAlignment(.leading)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 12) {
                        Label("journey.directory.reading_time_minutes".localized(with: guide.estimatedReadingTime), systemImage: "clock")
                        if guide.source != nil {
                            Label("journey.directory.official_sources".localized, systemImage: "checkmark.seal.fill")
                        }
                        Spacer(minLength: 8)
                        HStack(spacing: 6) {
                            Text("journey.directory.read".localized)
                            Image(systemName: "arrow.right")
                        }
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(JourneyVisual.lime, in: Capsule())
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white.opacity(0.86))
                }
                .padding(18)
            }
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))
            .stillShadow(RoundedRectangle(cornerRadius: 26, style: .continuous), color: .black.opacity(0.12), radius: 18, y: 10)
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.985, hapticStyle: .light))
        .accessibilityIdentifier("directory.featuredGuide")
    }
}

/// Topic tile: icon sticker, name and how many guides it holds.
struct JourneyGuideTopicTile: View {
    let title: String
    let icon: String
    let swatch: JourneyCategorySwatch
    let count: Int
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(selected ? .black : swatch.ink)
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(selected ? .black : JourneyVisual.primaryText)
                    .lineLimit(1)
                Text("\(count)")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundColor(selected ? .black.opacity(0.6) : JourneyVisual.secondaryText)
            }
            .padding(.horizontal, 14)
            .frame(height: 38)
            .background(selected ? JourneyVisual.lime : Theme.Colors.card, in: Capsule())
            .overlay(Capsule().stroke(selected ? Color.clear : JourneyVisual.softBorder, lineWidth: 1))
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.96, hapticStyle: .light))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
