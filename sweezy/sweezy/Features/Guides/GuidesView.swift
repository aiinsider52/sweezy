//
//  GuidesView.swift
//  sweezy
//
//  Created by Vladyslav Katash on 14.10.2025.
//  Redesigned: Hero featured card, category carousels, badges, reading progress, XP rewards

import SwiftUI
import UIKit

struct GuidesView: View {
    @EnvironmentObject private var appContainer: AppContainer
    @EnvironmentObject private var lockManager: AppLockManager
    @State private var searchText = ""
    @State private var selectedCategory: GuideCategory?
    @State private var selectedAudience: GuideAudienceStage?
    @StateObject private var subscriptionManager = SubscriptionManager.shared
    @Namespace private var animation
    
    // Optional initial category for deep-linking
    private let initialCategory: GuideCategory?
    
    init(initialCategory: GuideCategory? = nil) {
        self.initialCategory = initialCategory
        _selectedCategory = State(initialValue: initialCategory)
    }
    
    private var isPremium: Bool { subscriptionManager.hasFreeExtras }
    
    private let freeGuidesLimit: Int = .max
    
    private var allGuides: [Guide] {
        let guides = appContainer.contentService.searchGuides(query: "", category: nil, canton: appContainer.userProfile?.canton)
        guard let selectedAudience else { return guides }
        return guides.filter { $0.audienceStage == selectedAudience }
    }
    
    private var filteredGuides: [Guide] {
        appContainer.contentService.searchGuides(
            query: searchText,
            category: selectedCategory,
            canton: appContainer.userProfile?.canton
        )
    }
    
    private var featuredGuide: Guide? {
        // Recommend based on user profile or newest unread
        let unread = allGuides.filter { !appContainer.userStats.isGuideRead(id: $0.id) }
        if let canton = appContainer.userProfile?.canton {
            if let match = unread.first(where: { $0.cantonCodes.contains(canton.rawValue) }) {
                return match
            }
        }
        return unread.first ?? allGuides.first
    }
    
    private var categories: [GuideCategory] {
        GuideCategory.allCases
    }
    
    private func guidesForCategory(_ category: GuideCategory) -> [Guide] {
        allGuides.filter { $0.category == category }
    }
    
    var body: some View {
        NavigationStack {
            ZStack {
                JourneyPhotoBackground(imageName: JourneyBackdrop.alpine.rawValue, blurRadius: 7, darkness: 0.66)
                
                ScrollView(showsIndicators: false) {
                    VStack(spacing: Theme.Spacing.xl) {
                        // Search bar
                        searchBar
                        
                        // Category chips
                        audienceChips
                        categoryChips
                        
                        if searchText.isEmpty && selectedCategory == nil {
                            // Featured card
                            if let featured = featuredGuide {
                                featuredCard(featured)
                            }
                            
                            // Category carousels
                            ForEach(categories, id: \.self) { category in
                                let guides = guidesForCategory(category)
                                if !guides.isEmpty {
                                    categorySection(category, guides: guides)
                                }
                            }
                        } else {
                            // Filtered list
                            filteredList
                        }
                    }
                    .padding(.bottom, 100)
                }
            }
            .navigationTitle("guides.title".localized)
            .navigationBarTitleDisplayMode(.large)
            .refreshable {
                await appContainer.contentService.refreshContent()
                haptic(.light)
            }
        }
        .task { await subscriptionManager.load() }
        .journeyScreen(.alpine, darkness: 0.66)
    }
    
    // MARK: - Search Bar
    private var searchBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(Theme.Colors.textTertiary)
                TextField("Пошук гідів...".localized, text: $searchText)
                    .font(Theme.Typography.body)
                if !searchText.isEmpty {
                    Button { withAnimation { searchText = "" }; haptic(.light) } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(Theme.Colors.textTertiary)
                    }
                }
            }
            .padding(14)
            .background(.ultraThinMaterial)
            .cornerRadius(16)
        }
        .padding(.horizontal, Theme.Spacing.md)
    }
    
    // MARK: - Category Chips
    private var audienceChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                audienceChip(nil, title: "guides.audience.all".localized)
                ForEach(GuideAudienceStage.allCases) { stage in
                    audienceChip(stage, title: stage.title)
                }
            }
            .padding(.horizontal, Theme.Spacing.md)
        }
        .accessibilityLabel("Life stage")
    }

    private func audienceChip(_ stage: GuideAudienceStage?, title: String) -> some View {
        Button {
            withAnimation(.spring(response: 0.3)) { selectedAudience = stage }
        } label: {
            Text(title)
                .font(Theme.Typography.subheadline)
                .fontWeight(selectedAudience == stage ? .semibold : .regular)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(selectedAudience == stage ? Theme.Colors.accent.opacity(0.18) : Color.clear)
                .foregroundColor(selectedAudience == stage ? Theme.Colors.accent : Theme.Colors.textSecondary)
                .overlay(Capsule().stroke(selectedAudience == stage ? Theme.Colors.accent : Theme.Colors.chipBorder))
        }
        .buttonStyle(.plain)
    }

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                chipButton(nil, isSelected: selectedCategory == nil)
                ForEach(categories, id: \.self) { cat in
                    chipButton(cat, isSelected: selectedCategory == cat)
                }
            }
            .padding(.horizontal, Theme.Spacing.md)
        }
    }
    
    private func chipButton(_ category: GuideCategory?, isSelected: Bool) -> some View {
        Button {
            withAnimation(.spring(response: 0.3)) {
                selectedCategory = category
            }
            haptic(.light)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: category?.iconName ?? "square.grid.2x2")
                    .font(.system(size: 14, weight: .semibold))
                Text(category?.localizedName ?? "Всі".localized)
                    .font(Theme.Typography.subheadline)
                    .fontWeight(isSelected ? .semibold : .regular)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(isSelected ? (category?.swiftUIColor ?? Theme.Colors.accent).opacity(0.18) : Color.clear)
            .foregroundColor(isSelected ? (category?.swiftUIColor ?? Theme.Colors.accent) : Theme.Colors.textSecondary)
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(isSelected ? (category?.swiftUIColor ?? Theme.Colors.accent) : Theme.Colors.chipBorder, lineWidth: isSelected ? 2 : 1)
            )
            .cornerRadius(14)
        }
        .buttonStyle(.plain)
    }
    
    // MARK: - Featured Card
    private func featuredCard(_ guide: Guide) -> some View {
        NavigationLink(destination: GuideDetailView(guide: guide)) {
            ZStack(alignment: .bottomLeading) {
                // Background gradient
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [guide.category.swiftUIColor, guide.category.swiftUIColor.opacity(0.6)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(height: 220)
                
                // Decorative icon
                Image(systemName: guide.category.iconName)
                    .font(.system(size: 120, weight: .thin))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .offset(x: 140, y: -20)
                
                // Content
                VStack(alignment: .leading, spacing: 12) {
                    // Badges
                    HStack(spacing: 8) {
                        guideBadge("Рекомендовано".localized, color: .white, textColor: guide.category.swiftUIColor)
                        if guide.isNew {
                            guideBadge("NEW", color: .red, textColor: .white)
                        }
                        if guide.isPremium && !isPremium {
                            guideBadge("PRO", color: Color.yellow, textColor: .black)
                        }
                        let quotaLocked = (!isPremium && appContainer.userStats.guidesReadCount >= freeGuidesLimit && !appContainer.userStats.isGuideRead(id: guide.id))
                        if quotaLocked {
                            guideBadge("LOCK", color: Color.gray.opacity(0.9), textColor: .white)
                        }
                    }
                    
                    Spacer()
                    
                    Text(guide.title)
                        .font(.system(size: 22, weight: .bold, design: .default))
                        .foregroundColor(JourneyVisual.primaryText)
                        .lineLimit(2)
                    
                    if let subtitle = guide.subtitle {
                        Text(subtitle)
                            .font(Theme.Typography.subheadline)
                            .foregroundColor(JourneyVisual.secondaryText)
                            .lineLimit(2)
                    }
                    
                    HStack(spacing: 16) {
                        Label("%@ хв".localized(with: "\(guide.estimatedReadingTime)"), systemImage: "clock")
                        if appContainer.userStats.isGuideRead(id: guide.id) {
                            Label("Прочитано".localized, systemImage: "checkmark.circle.fill")
                        }
                    }
                    .font(Theme.Typography.caption)
                    .foregroundColor(JourneyVisual.secondaryText)
                }
                .padding(20)
            }
            .frame(height: 220)
            .shadow(color: guide.category.swiftUIColor.opacity(0.4), radius: 16, x: 0, y: 8)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Theme.Spacing.md)
    }
    
    // MARK: - Category Section
    private func categorySection(_ category: GuideCategory, guides: [Guide]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack {
                Image(systemName: category.iconName)
                    .foregroundColor(category.swiftUIColor)
                Text(category.localizedName)
                    .font(Theme.Typography.headline)
                    .foregroundColor(Theme.Colors.textPrimary)
                Spacer()
                Button {
                    withAnimation { selectedCategory = category }
                    haptic(.light)
                } label: {
                    Text("Всі".localized)
                        .font(Theme.Typography.subheadline)
                        .foregroundColor(JourneyVisual.accentText)
                }
            }
            .padding(.horizontal, Theme.Spacing.md)
            
            // Horizontal scroll
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(guides.prefix(6)) { guide in
                        NavigationLink(destination: GuideDetailView(guide: guide)) {
                            compactGuideCard(guide)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, Theme.Spacing.md)
            }
        }
    }
    
    private func compactGuideCard(_ guide: Guide) -> some View {
        let isRead = appContainer.userStats.isGuideRead(id: guide.id)
        return VStack(alignment: .leading, spacing: 0) {
            // Hero area with gradient
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [guide.category.swiftUIColor.opacity(0.85), guide.category.swiftUIColor.opacity(0.5)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 165, height: 95)

                // Decorative icon
                Image(systemName: guide.category.iconName)
                    .font(.system(size: 44, weight: .thin))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                    .offset(x: -8, y: -6)

                // Bottom: time + read badge
                HStack(spacing: 6) {
                    Label("%@ хв".localized(with: "\(guide.estimatedReadingTime)"), systemImage: "clock")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(JourneyVisual.secondaryText)
                    Spacer()
                    if isRead {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundColor(JourneyVisual.primaryText)
                    } else if guide.isNew {
                        smallBadge("NEW", color: .red)
                    } else if guide.isPremium && !isPremium {
                        smallBadge("PRO", color: .yellow)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            }
            .frame(width: 165, height: 95)

            // Title
            Text(guide.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(isRead ? Theme.Colors.textSecondary : Theme.Colors.textPrimary)
                .lineLimit(2)
                .frame(width: 165, alignment: .leading)
                .padding(.horizontal, 4)
                .padding(.top, 8)
                .padding(.bottom, 4)
        }
        .frame(width: 165)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.Colors.secondaryBackground)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(isRead ? Color.green.opacity(0.2) : Theme.Colors.chipBorder, lineWidth: 1)
        )
    }
    
    // MARK: - Filtered List
    private var filteredList: some View {
        LazyVStack(spacing: 14) {
            if filteredGuides.isEmpty {
                emptyState
            } else {
                ForEach(filteredGuides) { guide in
                    NavigationLink(destination: GuideDetailView(guide: guide)) {
                        listGuideCard(guide)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, Theme.Spacing.md)
    }
    
    private func listGuideCard(_ guide: Guide) -> some View {
        let isRead = appContainer.userStats.isGuideRead(id: guide.id)
        return HStack(spacing: 0) {
            // Left accent strip
            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                .fill(isRead ? Color.green : guide.category.swiftUIColor)
                .frame(width: 4)
                .padding(.vertical, 10)
                .padding(.leading, 6)

            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(guide.category.swiftUIColor.opacity(isRead ? 0.08 : 0.13))
                        .frame(width: 50, height: 50)
                    Image(systemName: isRead ? "checkmark.circle.fill" : guide.category.iconName)
                        .font(.system(size: 20, weight: .medium))
                        .foregroundColor(isRead ? .green : guide.category.swiftUIColor)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(guide.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(isRead ? Theme.Colors.textSecondary : Theme.Colors.textPrimary)
                            .lineLimit(2)
                        if guide.isNew { smallBadge("NEW", color: .red) }
                        if guide.isPremium && !isPremium { smallBadge("PRO", color: .yellow) }
                    }
                    if let subtitle = guide.subtitle {
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundColor(Theme.Colors.textSecondary)
                            .lineLimit(1)
                    }
                    HStack(spacing: 10) {
                        Label("%@ хв".localized(with: "\(guide.estimatedReadingTime)"), systemImage: "clock")
                        if isRead {
                            Label("Прочитано".localized, systemImage: "checkmark.circle.fill")
                                .foregroundColor(.green)
                        }
                    }
                    .font(.system(size: 11))
                    .foregroundColor(Theme.Colors.textTertiary)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.Colors.textTertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
        }
        .background(.ultraThinMaterial)
        .cornerRadius(16)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(isRead ? Color.green.opacity(0.2) : Theme.Colors.chipBorder, lineWidth: 1)
        )
    }
    
    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 48))
                .foregroundColor(Theme.Colors.textTertiary)
            Text("Нічого не знайдено".localized)
                .font(Theme.Typography.headline)
                .foregroundColor(Theme.Colors.textPrimary)
            Text("Спробуйте змінити пошук або фільтри".localized)
                .font(Theme.Typography.subheadline)
                .foregroundColor(Theme.Colors.textSecondary)
            Button {
                withAnimation {
                    searchText = ""
                    selectedCategory = nil
                }
                haptic(.light)
            } label: {
                Text("Скинути фільтри".localized)
                    .font(Theme.Typography.subheadline)
                    .fontWeight(.semibold)
                    .foregroundColor(JourneyVisual.primaryText)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(Theme.Colors.accent)
                    .cornerRadius(14)
            }
        }
        .padding(.vertical, 60)
    }
    
    // MARK: - Helpers
    private func guideBadge(_ text: String, color: Color, textColor: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .foregroundColor(textColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(color))
    }
    
    private func smallBadge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .bold))
            .foregroundColor(color == .yellow ? .black : .white)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Capsule().fill(color))
    }
    
    private func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
    
    // MARK: - Template Helpers
    private func templateCategoryMatchesGuide(templateCategory: TemplateCategory, guideCategory: GuideCategory) -> Bool {
        switch (templateCategory, guideCategory) {
        case (.government, .documents), (.government, .legal), (.government, .integration):
            return true
        case (.housing, .housing):
            return true
        case (.employment, .work), (.employment, .finance):
            return true
        case (.insurance, .insurance), (.insurance, .healthcare):
            return true
        case (.healthcare, .healthcare):
            return true
        case (.education, .education):
            return true
        case (.legal, .legal):
            return true
        case (.banking, .finance), (.banking, .banking):
            return true
        case (.complaint, _), (.request, _), (.application, _), (.notification, _):
            // Generic templates are likely useful across categories
            return true
        default:
            return false
        }
    }
}

// MARK: - Guide Detail View (Redesigned)

struct GuideDetailView: View {
    let guide: Guide
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appContainer: AppContainer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scrollOffset: CGFloat = 0
    @State private var showShareSheet = false
    @State private var showXPToast = false
    @State private var didAwardXP = false
    @State private var timeOnPage: TimeInterval = 0
    @State private var timerActive: Bool = false
    @State private var selectedTemplateFilter: RelatedTemplateFilter?
    @State private var selectedMarketplaceCategory: ServiceCategory?
    @State private var showSubscription = false
    @StateObject private var subscriptionManager = SubscriptionManager.shared
    
    private let freeGuidesLimit: Int = .max

    private var isPremium: Bool { subscriptionManager.hasFreeExtras }
    
    private var isLocked: Bool {
        guide.isPremium && !isPremium
    }
    
    private var calculatedReadingMinutes: Int {
        max(1, guide.bodyMarkdown.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count / 200)
    }
    
    private var readingProgress: Double {
        // Simple scroll-based progress
        let maxScroll: CGFloat = 1000
        return min(1.0, max(0, scrollOffset / maxScroll))
    }

    /// Minimal время (в секундах), которое пользователь должен провести на екрані гайда,
    /// чтобы вважати, що він хоча б поверхнево прочитав матеріал.
    /// Базируемся на estimatedReadingTime, але обмежуємо діапазон 30–120 секунд.
    private var minReadSeconds: TimeInterval {
        let estMinutes = max(1, guide.estimatedReadingTime)
        let base = Double(estMinutes) * 30.0 // ~30 сек на заявленную хвилину
        return min(120, max(30, base))
    }
    
    // Related templates matched by category/tags/locale
    private var relatedTemplates: [DocumentTemplate] {
        let localeTemplates = appContainer.contentService.getTemplatesForLocale(appContainer.currentLocale.identifier)
        
        // Match by category
        let categoryMatches = localeTemplates.filter { templateCategoryMatchesGuide(templateCategory: $0.category, guideCategory: guide.category) }
        
        // Match by overlapping tags (case-insensitive)
        let guideTags = Set(guide.tags.map { $0.lowercased() })
        let tagMatches = localeTemplates.filter { template in
            let tmplTags = Set(template.tags.map { $0.lowercased() })
            return !guideTags.isDisjoint(with: tmplTags)
        }
        
        // Merge preserving order, cap to 4 to stay light
        var merged: [DocumentTemplate] = []
        func appendUnique(_ templates: [DocumentTemplate]) {
            for t in templates where !merged.contains(t) {
                merged.append(t)
                if merged.count >= 4 { break }
            }
        }
        appendUnique(categoryMatches)
        appendUnique(tagMatches)
        
        // Fallback: if still empty, take top priority templates
        if merged.isEmpty {
            appendUnique(localeTemplates.prefix(3).map { $0 })
        }
        
        return merged
    }

    private var summaryText: String? {
        let trimmed = guide.summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private var relatedChecklist: Checklist? {
        guard let rawID = guide.relatedChecklistId?.trimmingCharacters(in: .whitespacesAndNewlines),
              let uuid = UUID(uuidString: rawID) else {
            return nil
        }
        return appContainer.contentService.getChecklist(by: uuid)
    }

    private var explicitRelatedTemplates: [DocumentTemplate] {
        guard !guide.relatedTemplateIds.isEmpty else { return [] }

        let requestedIDs = Set(guide.relatedTemplateIds.map { $0.lowercased() })
        return appContainer.contentService.templates.filter {
            requestedIDs.contains($0.id.uuidString.lowercased())
        }
    }

    private var marketplaceCategories: [ServiceCategory] {
        guide.relatedMarketplaceTags.compactMap { ServiceCategory(rawValue: $0.lowercased()) }
    }

    private var primaryMarketplaceCategory: ServiceCategory? {
        marketplaceCategories.first
    }

    private var shouldShowTrustSignal: Bool {
        guide.verifiedAt != nil
    }

    private var hasNextSteps: Bool {
        relatedChecklist != nil || !explicitRelatedTemplates.isEmpty || primaryMarketplaceCategory != nil
    }
    
    var body: some View {
        Group {
            if isLocked {
                guidePremiumGate
            } else {
                JourneyGuideArticleView(guide: guide)
            }
        }
        .task { await subscriptionManager.load() }
        .fullScreenCover(isPresented: $showSubscription) {
            SubscriptionView(source: .guides)
        }
    }

    private var guidePremiumGate: some View {
        ZStack {
            JourneyPhotoBackground(imageName: JourneyBackdrop.alpine.rawValue, blurRadius: 4, darkness: 0.72)
            VStack(spacing: 18) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundColor(Theme.Colors.textPrimary)
                Text(guide.title)
                    .font(.system(size: 28, weight: .bold, design: .default))
                    .foregroundColor(JourneyVisual.primaryText)
                    .multilineTextAlignment(.center)
                Text("Цей матеріал входить до Sweezy Plus".localized)
                    .foregroundColor(JourneyVisual.secondaryText)
                Button("Відкрити Plus".localized) { showSubscription = true }
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(.black)
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
                    .background(JourneyVisual.lime)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .padding(24)
        }
    }

    private var legacyBody: some View {
        ZStack(alignment: .top) {
            // Reading progress bar
            GeometryReader { geo in
                Rectangle()
                    .fill(Theme.Colors.primary)
                    .frame(width: geo.size.width * readingProgress, height: 3)
            }
            .frame(height: 3)
            .zIndex(100)
            
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    // Hero
                    heroSection
                    
                    // Content
                    VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                        if summaryText != nil {
                            tldrSection
                        }

                        if shouldShowTrustSignal {
                            trustSignalRow
                        }

                        if summaryText != nil || shouldShowTrustSignal {
                            Divider().background(Theme.Colors.chipBorder)
                        }
                        
                        // Main content (with blur if locked)
                        contentSection
                        
                        // Templates step-by-step (only when unlocked)
                        if !relatedTemplates.isEmpty && !isLocked {
                            templateStepsSection
                        }
                        
                        // Links
                        if !guide.links.isEmpty && !isLocked {
                            linksSection
                        }
                        
                        // Tags
                        if !guide.tags.isEmpty {
                            tagsSection
                        }

                        if hasNextSteps && !isLocked {
                            nextStepsSection
                        }
                        
                        // XP reward info
                        if !appContainer.userStats.isGuideRead(id: guide.id) && !isLocked {
                            xpRewardBanner
                        }
                    }
                    .padding(Theme.Spacing.md)
                }
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(
                            key: ScrollOffsetKey.self,
                            value: -geo.frame(in: .named("scroll")).origin.y
                        )
                    }
                )
            }
            .coordinateSpace(name: "scroll")
            .onPreferenceChange(ScrollOffsetKey.self) { scrollOffset = $0 }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { showShareSheet = true; haptic(.light) } label: {
                    Image(systemName: "square.and.arrow.up")
                        .foregroundColor(JourneyVisual.accentStrong)
                }
            }
        }
        .background(Color.clear)
        .journeyScreen(.alpine, darkness: 0.7)
        .sheet(isPresented: $showShareSheet) {
            GuidesShareSheet(items: [guide.title, guide.bodyMarkdown])
        }
        .sheet(item: $selectedTemplateFilter) { filter in
            NavigationStack {
                TemplatesView(initialTemplateIDs: filter.templateIDs)
            }
        }
        .sheet(item: $selectedMarketplaceCategory) { category in
            MarketplaceView(initialCategory: category)
        }
        .overlay(alignment: .top) {
            if showXPToast {
                xpToast
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .onAppear {
            // Стартуємо таймер читання тільки коли екран видимий
            timerActive = true
        }
        .onDisappear {
            timerActive = false
        }
        // Плавно відслідковуємо "реальне" читання:
        //  - користувач проводить на сторінці minReadSeconds
        //  - а також проскролив хоча б ~40% контенту (readingProgress >= 0.4)
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            guard timerActive, !didAwardXP, !isLocked else { return }
            timeOnPage += 1
            let hasTime = timeOnPage >= minReadSeconds
            let hasScroll = readingProgress >= 0.4
            let wasReadBefore = appContainer.userStats.isGuideRead(id: guide.id)
            guard hasTime, hasScroll, !wasReadBefore else { return }
            
            // Фіксуємо "прочитано" і даємо XP тільки один раз
            appContainer.userStats.markGuideRead(id: guide.id)
            AppReviewManager.recordGuideRead()
            appContainer.analytics.track("guide_read", properties: ["guide_id": guide.id, "category": guide.category.rawValue])
            didAwardXP = true
            
            // Анімація тоста з XP така ж, як була раніше
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                withAnimation(.spring(response: reduceMotion ? 0.01 : 0.4,
                                      dampingFraction: 0.8)) {
                    showXPToast = true
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
                    withAnimation(.easeInOut(duration: reduceMotion ? 0.1 : 0.25)) {
                        showXPToast = false
                    }
                }
            }
        }
    }
    
    // MARK: - Hero Section
    private var heroSection: some View {
        ZStack(alignment: .bottomLeading) {
            // Gradient background
            LinearGradient(
                colors: [guide.category.swiftUIColor, guide.category.swiftUIColor.opacity(0.5)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .frame(height: 260)
            .overlay(
                Image(systemName: guide.category.iconName)
                    .font(.system(size: 140, weight: .thin))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .offset(x: 100, y: -30)
            )
            .overlay(
                LinearGradient(colors: [.clear, .black.opacity(0.4)], startPoint: .top, endPoint: .bottom)
            )
            
            // Content
            VStack(alignment: .leading, spacing: 12) {
                // Badges
                HStack(spacing: 8) {
                    categoryBadge
                    if guide.isNew {
                        Text("NEW")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(JourneyVisual.primaryText)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.red))
                    }
                    if Sales.isOpen, guide.isPremium {
                        Text("PRO")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.black)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.yellow))
                    }
                    if appContainer.userStats.isGuideRead(id: guide.id) {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.circle.fill")
                            Text("Прочитано".localized)
                        }
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(JourneyVisual.primaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.green.opacity(0.8)))
                    }
                }
                
                Spacer()
                
                Text(guide.title)
                    .font(.system(size: 26, weight: .bold, design: .default))
                    .foregroundColor(JourneyVisual.primaryText)
                    .lineLimit(3)
                
                if let subtitle = guide.subtitle {
                    Text(subtitle)
                        .font(Theme.Typography.subheadline)
                        .foregroundColor(JourneyVisual.secondaryText)
                        .lineLimit(2)
                }
                
                // Meta
                HStack(spacing: 16) {
                    Label("≈ %@ хв читання".localized(with: "\(calculatedReadingMinutes)"), systemImage: "clock")
                    Label(formatDate(guide.lastUpdated), systemImage: "calendar")
                }
                .font(.system(size: 13, weight: .regular))
                .foregroundColor(JourneyVisual.secondaryText)
            }
            .padding(20)
        }
        .frame(height: 260)
    }
    
    private var categoryBadge: some View {
        HStack(spacing: 6) {
            Image(systemName: guide.category.iconName)
            Text(guide.category.localizedName)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundColor(JourneyVisual.primaryText)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial)
        .clipShape(Capsule())
    }
    
    // MARK: - TL;DR Section
    private var tldrSection: some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(Theme.Colors.primary)
                .frame(width: 3)

            Text(summaryText ?? "")
                .font(Theme.Typography.body)
                .foregroundColor(Theme.Colors.textPrimary)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.Colors.secondaryBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var trustSignalRow: some View {
        Group {
            if let sourceURL = trustSourceURL {
                Link(destination: sourceURL) {
                    HStack(spacing: 7) {
                        trustSignalContent
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(JourneyVisual.accentStrong)
                    }
                }
                .buttonStyle(.plain)
            } else {
                HStack(spacing: 7) {
                    trustSignalContent
                    Spacer()
                    Text("Джерело потребує перевірки".localized)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.orange)
                }
            }
        }
        .padding(12)
        .background(Theme.Colors.adaptiveCard.opacity(0.72))
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    private var trustSignalContent: some View {
        HStack(spacing: 6) {
            Image(systemName: trustSourceURL == nil ? "exclamationmark.shield.fill" : "checkmark.seal.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(trustSourceURL == nil ? .orange : Theme.Colors.primary)
            Text(trustSignalText)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(Theme.Colors.textTertiary)
                .lineLimit(2)
        }
    }

    private var trustSignalText: String {
        let verified = "guides.verified".localized(with: formatMonthYear(guide.verifiedAt ?? guide.lastUpdated))
        guard let source = guide.source?.trimmingCharacters(in: .whitespacesAndNewlines), !source.isEmpty else {
            return verified
        }
        return "\(verified) · \(source)"
    }

    private var trustSourceURL: URL? {
        if let source = guide.source?.trimmingCharacters(in: .whitespacesAndNewlines),
           let url = URL(string: source),
           ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            return url
        }
        return guide.links.compactMap(\.asURL).first { url in
            guard let host = url.host?.lowercased() else { return false }
            return host.hasSuffix("admin.ch") || host.hasSuffix("ch.ch") || host.hasSuffix("zh.ch") || host.hasSuffix("vd.ch") || host.hasSuffix("ge.ch")
        }
    }

    private var nextStepsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("guides.next_steps".localized)
                .font(Theme.Typography.headline)
                .fontWeight(.semibold)
                .foregroundColor(Theme.Colors.textPrimary)

            VStack(spacing: 10) {
                if let checklist = relatedChecklist {
                    NavigationLink {
                        ChecklistDetailView(checklist: checklist)
                    } label: {
                        nextStepCard(
                            title: "guides.next_steps.open_checklist".localized,
                            subtitle: checklist.title,
                            icon: "checklist"
                        )
                    }
                    .buttonStyle(.plain)
                }

                ForEach(explicitRelatedTemplates, id: \.id) { template in
                    Button {
                        selectedTemplateFilter = RelatedTemplateFilter(templateIDs: [template.id.uuidString])
                    } label: {
                        nextStepCard(
                            title: "guides.next_steps.open_template".localized,
                            subtitle: template.title,
                            icon: "doc.text.fill"
                        )
                    }
                    .buttonStyle(.plain)
                }

                if let marketplaceCategory = primaryMarketplaceCategory {
                    Button {
                        selectedMarketplaceCategory = marketplaceCategory
                    } label: {
                        nextStepCard(
                            title: "guides.next_steps.find_specialist".localized,
                            subtitle: marketplaceCategories.map(\.displayName).joined(separator: " · "),
                            icon: "storefront.fill"
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .background(Theme.Colors.secondaryBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
    
    // MARK: - Content Section
    @ViewBuilder
    private var contentSection: some View {
        if isLocked {
            Text("Цей матеріал доступний у Sweezy Plus.".localized)
        } else {
            MarkdownContentView(content: guide.bodyMarkdown)
        }
    }
    
    // MARK: - Template Steps Section
    private var templateStepsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Документи за кроками".localized)
                .font(Theme.Typography.headline)
                .fontWeight(.semibold)
                .foregroundColor(Theme.Colors.textPrimary)
            
            Text("Заповніть потрібні шаблони одразу під час читання гайда.".localized)
                .font(Theme.Typography.subheadline)
                .foregroundColor(Theme.Colors.textSecondary)
            
            VStack(spacing: 12) {
                ForEach(Array(relatedTemplates.enumerated()), id: \.element.id) { index, template in
                    TemplateStepCard(
                        stepNumber: index + 1,
                        template: template,
                        accent: guide.category.swiftUIColor
                    )
                }
            }
        }
        .padding(16)
        .background(Theme.Colors.primaryBackground)
        .cornerRadius(16)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Theme.Colors.chipBorder, lineWidth: 1)
        )
    }
    
    // MARK: - Links Section
    private var linksSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Корисні посилання".localized)
                .font(Theme.Typography.headline)
                .fontWeight(.semibold)
                .foregroundColor(Theme.Colors.textPrimary)
            
            ForEach(guide.links) { link in
                LinkRow(link: link, categoryColor: guide.category.swiftUIColor)
            }
        }
    }
    
    // MARK: - Tags Section
    private var tagsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Теги".localized)
                .font(Theme.Typography.headline)
                .fontWeight(.semibold)
                .foregroundColor(Theme.Colors.textPrimary)
            
            FlowLayout(spacing: 8) {
                ForEach(guide.tags, id: \.self) { tag in
                    Text("#\(tag)")
                        .font(Theme.Typography.caption)
                        .foregroundColor(Theme.Colors.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Theme.Colors.chipBackground)
                        .cornerRadius(12)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(Theme.Colors.chipBorder, lineWidth: 1)
                        )
                }
            }
        }
    }
    
    // MARK: - XP Reward Banner
    private var xpRewardBanner: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(LinearGradient(colors: [.yellow, .orange], startPoint: .top, endPoint: .bottom))
                    .frame(width: 44, height: 44)
                Text("⭐")
                    .font(.system(size: 22))
            }
            
            VStack(alignment: .leading, spacing: 2) {
                Text("Отримайте +50 XP".localized)
                    .font(Theme.Typography.subheadline)
                    .fontWeight(.semibold)
                    .foregroundColor(Theme.Colors.textPrimary)
                Text("Дочитайте гід до кінця".localized)
                    .font(Theme.Typography.caption)
                    .foregroundColor(Theme.Colors.textSecondary)
            }
            
            Spacer()
        }
        .padding(16)
        .background(
            LinearGradient(colors: [.yellow.opacity(0.15), .orange.opacity(0.1)], startPoint: .leading, endPoint: .trailing)
        )
        .cornerRadius(16)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.yellow.opacity(0.3), lineWidth: 1)
        )
    }
    
    // MARK: - XP Toast
    private var xpToast: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(LinearGradient(colors: [.yellow, .orange], startPoint: .top, endPoint: .bottom))
                    .frame(width: 20, height: 20)
                Image(systemName: "star.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
            }
            Text("+50 XP")
                .font(.system(size: 15, weight: .semibold, design: .default))
                .foregroundColor(Theme.Colors.textPrimary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(LinearGradient(colors: [.yellow.opacity(0.9), .orange.opacity(0.9)],
                                       startPoint: .leading, endPoint: .trailing), lineWidth: 1.2)
        )
        .cornerRadius(14)
        .shadow(color: .black.opacity(0.08), radius: 8, x: 0, y: 6)
        .padding(.top, 56)
    }
    
    // MARK: - Helpers
    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        return formatter.string(from: date)
    }

    private func formatMonthYear(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: appContainer.currentLocale.identifier)
        formatter.dateFormat = "LLLL yyyy"
        return formatter.string(from: date)
    }
    
    private func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }

    private func nextStepCard(title: String, subtitle: String, icon: String) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.Colors.primary.opacity(0.12))
                    .frame(width: 40, height: 40)

                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(JourneyVisual.accentStrong)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Theme.Colors.textPrimary)
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundColor(Theme.Colors.textSecondary)
                    .multilineTextAlignment(.leading)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Theme.Colors.textTertiary)
        }
        .padding(12)
        .background(Theme.Colors.primaryBackground.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
    
    // MARK: - Template Helpers (in-scope)
    private func templateCategoryMatchesGuide(templateCategory: TemplateCategory, guideCategory: GuideCategory) -> Bool {
        switch (templateCategory, guideCategory) {
        case (.government, .documents), (.government, .legal), (.government, .integration):
            return true
        case (.housing, .housing):
            return true
        case (.employment, .work), (.employment, .finance):
            return true
        case (.insurance, .insurance), (.insurance, .healthcare):
            return true
        case (.healthcare, .healthcare):
            return true
        case (.education, .education):
            return true
        case (.legal, .legal):
            return true
        case (.banking, .finance), (.banking, .banking):
            return true
        case (.complaint, _), (.request, _), (.application, _), (.notification, _):
            return true
        default:
            return false
        }
    }
}

// MARK: - Scroll Offset Preference Key

private struct RelatedTemplateFilter: Identifiable {
    let templateIDs: [String]

    var id: String {
        templateIDs.joined(separator: "|")
    }
}

private struct ScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

// MARK: - Supporting Views

struct TemplateStepCard: View {
    let stepNumber: Int
    let template: DocumentTemplate
    let accent: Color
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Circle()
                    .fill(accent.opacity(0.15))
                    .frame(width: 32, height: 32)
                    .overlay(
                        Text("\(stepNumber)")
                            .font(.system(size: 14, weight: .bold, design: .default))
                            .foregroundColor(JourneyVisual.accentText)
                    )
                
                VStack(alignment: .leading, spacing: 4) {
                    Text(template.title)
                        .font(Theme.Typography.subheadline)
                        .fontWeight(.semibold)
                        .foregroundColor(Theme.Colors.textPrimary)
                        .lineLimit(2)
                    Text(template.description)
                        .font(Theme.Typography.caption)
                        .foregroundColor(Theme.Colors.textSecondary)
                        .lineLimit(2)
                }
                Spacer()
            }
            
            HStack(spacing: 8) {
                badge(title: template.category.localizedName, icon: template.category.iconName, color: accent.opacity(0.15), textColor: accent)
                badge(title: template.language.uppercased(), icon: "globe", color: Color.gray.opacity(0.15), textColor: Theme.Colors.textSecondary)
                if template.isOfficial {
                    badge(title: "Офіційний".localized, icon: "checkmark.seal.fill", color: Color.green.opacity(0.15), textColor: .green)
                }
            }
            
            HStack(spacing: 10) {
                NavigationLink {
                    TemplateDetailView(template: template)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "eye")
                        Text("Переглянути".localized)
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .padding(.vertical, 10)
                    .padding(.horizontal, 14)
                    .background(accent.opacity(0.12))
                    .foregroundColor(JourneyVisual.accentText)
                    .cornerRadius(12)
                }
                
                Spacer()
                
                Button {
                    let content = template.generateContent(with: [:])
                    UIPasteboard.general.string = content
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.on.doc.fill")
                        Text("Скопіювати".localized)
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .padding(.vertical, 10)
                    .padding(.horizontal, 14)
                    .background(Color(.systemGray6))
                    .foregroundColor(Theme.Colors.textPrimary)
                    .cornerRadius(12)
                }
            }
        }
        .padding(14)
        .background(.ultraThinMaterial)
        .cornerRadius(14)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(accent.opacity(0.25), lineWidth: 1)
        )
    }
    
    private func badge(title: String, icon: String, color: Color, textColor: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
            Text(title)
                .font(.system(size: 11, weight: .semibold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(color)
        .foregroundColor(textColor)
        .cornerRadius(10)
    }
}

struct LinkRow: View {
    let link: GuideLink
    let categoryColor: Color
    @State private var isPressed = false
    
    var body: some View {
        Button {
            if let url = URL(string: link.url) {
                UIApplication.shared.open(url)
            }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(categoryColor.opacity(0.15))
                        .frame(width: 44, height: 44)
                    Image(systemName: link.type.iconName)
                        .font(.system(size: 18))
                        .foregroundColor(categoryColor)
                }
                
                VStack(alignment: .leading, spacing: 2) {
                    Text(link.title)
                        .font(Theme.Typography.subheadline)
                        .fontWeight(.semibold)
                        .foregroundColor(Theme.Colors.textPrimary)
                    if let desc = link.description {
                        Text(desc)
                            .font(Theme.Typography.caption)
                            .foregroundColor(Theme.Colors.textSecondary)
                            .lineLimit(1)
                    }
                }
                
                Spacer()
                
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(categoryColor)
            }
            .padding(14)
            .background(.ultraThinMaterial)
            .cornerRadius(16)
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(categoryColor.opacity(0.2), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .scaleEffect(isPressed ? 0.97 : 1)
        .animation(.spring(response: 0.3), value: isPressed)
        .onLongPressGesture(minimumDuration: .infinity, pressing: { isPressed = $0 }, perform: {})
    }
}

struct MarkdownContentView: View {
    let content: String
    
    var estimatedMinutes: Int {
        max(1, content.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count / 200)
    }
    
    var body: some View {
        let blocks = Self.parseBlocks(content)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .tint(JourneyVisual.accentText)
    }
    
    // MARK: - Block Renderer
    
    @ViewBuilder
    private func blockView(_ block: MarkdownBlock) -> some View {
        switch block {
        case .heading1(let text):
            VStack(alignment: .leading, spacing: 6) {
                inlineText(text)
                    .font(.system(size: 24, weight: .bold, design: .default))
                    .foregroundColor(Theme.Colors.textPrimary)
                Rectangle()
                    .fill(Theme.Colors.accent)
                    .frame(width: 44, height: 3)
                    .cornerRadius(1.5)
            }
            .padding(.top, 28)
            .padding(.bottom, 4)
            
        case .heading2(let text):
            VStack(alignment: .leading, spacing: 6) {
                inlineText(text)
                    .font(.system(size: 20, weight: .bold, design: .default))
                    .foregroundColor(Theme.Colors.textPrimary)
                Rectangle()
                    .fill(Theme.Colors.primary.opacity(0.3))
                    .frame(height: 1)
            }
            .padding(.top, 24)
            .padding(.bottom, 4)
            
        case .heading3(let text):
            inlineText(text)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(Theme.Colors.textPrimary)
                .padding(.top, 16)
                .padding(.bottom, 2)
            
        case .paragraph(let text):
            inlineText(text)
                .font(Theme.Typography.body)
                .foregroundColor(Theme.Colors.textPrimary)
                .lineSpacing(6)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            
        case .bullet(let text):
            HStack(alignment: .top, spacing: 12) {
                Circle()
                    .fill(Theme.Colors.primary)
                    .frame(width: 6, height: 6)
                    .padding(.top, 8)
                inlineText(text)
                    .font(Theme.Typography.body)
                    .foregroundColor(Theme.Colors.textPrimary)
                    .lineSpacing(6)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, 16)
            .padding(.top, 4)
            
        case .numbered(let number, let text):
            HStack(alignment: .top, spacing: 10) {
                Text("\(number).")
                    .font(.system(size: 17, weight: .semibold, design: .default))
                    .foregroundColor(JourneyVisual.accentText)
                    .frame(width: 24, alignment: .trailing)
                inlineText(text)
                    .font(Theme.Typography.body)
                    .foregroundColor(Theme.Colors.textPrimary)
                    .lineSpacing(6)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, 16)
            .padding(.top, 4)
            
        case .blockquote(let text):
            HStack(alignment: .top, spacing: 0) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Theme.Colors.primary)
                    .frame(width: 3)
                
                VStack(alignment: .leading) {
                    inlineText(text)
                        .font(Theme.Typography.body)
                        .foregroundColor(Theme.Colors.textSecondary)
                        .lineSpacing(6)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.Colors.adaptiveCard)
            .cornerRadius(8)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Theme.Colors.adaptiveBorder.opacity(0.45), lineWidth: 1)
            )
            .padding(.top, 8)
            
        case .task(let text, let done):
            HStack(spacing: 12) {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .foregroundColor(done ? Theme.Colors.success : Theme.Colors.textTertiary)
                    .font(.system(size: 18))
                inlineText(text)
                    .font(Theme.Typography.body)
                    .strikethrough(done)
                    .foregroundColor(done ? Theme.Colors.textSecondary : Theme.Colors.textPrimary)
            }
            .padding(.vertical, 2)
            
        case .separator:
            Divider()
                .background(Theme.Colors.chipBorder)
                .padding(.vertical, 8)
        }
    }
    
    // MARK: - Inline Markdown (bold, italic, links, code)
    
    private func inlineText(_ markdown: String) -> Text {
        guard var attributed = try? AttributedString(
            markdown: markdown,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) else {
            return Text(markdown)
        }
        
        for run in attributed.runs {
            let range = run.range
            if run.link != nil {
                attributed[range].underlineStyle = .single
            }
        }
        
        return Text(attributed)
    }
    
    // MARK: - Block-Level Parser
    
    static func parseBlocks(_ text: String) -> [MarkdownBlock] {
        let lines = text.components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var i = 0
        
        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            
            if trimmed.isEmpty {
                i += 1
                continue
            }
            
            // Headings (order matters: check ### before ##)
            if trimmed.hasPrefix("### ") {
                blocks.append(.heading3(String(trimmed.dropFirst(4))))
            } else if trimmed.hasPrefix("## ") {
                blocks.append(.heading2(String(trimmed.dropFirst(3))))
            } else if trimmed.hasPrefix("# ") {
                blocks.append(.heading1(String(trimmed.dropFirst(2))))
            }
            // Blockquote — group consecutive > lines
            else if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while i < lines.count {
                    let ql = lines[i].trimmingCharacters(in: .whitespaces)
                    if ql.hasPrefix("> ") {
                        quoteLines.append(String(ql.dropFirst(2)))
                        i += 1
                    } else if ql == ">" {
                        quoteLines.append("")
                        i += 1
                    } else if ql.hasPrefix(">") {
                        quoteLines.append(String(ql.dropFirst(1)))
                        i += 1
                    } else {
                        break
                    }
                }
                blocks.append(.blockquote(quoteLines.joined(separator: "\n")))
                continue
            }
            // Separator
            else if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                blocks.append(.separator)
            }
            // Task list
            else if trimmed.hasPrefix("- [ ] ") {
                blocks.append(.task(text: String(trimmed.dropFirst(6)), done: false))
            } else if trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") {
                blocks.append(.task(text: String(trimmed.dropFirst(6)), done: true))
            }
            // Bullet list
            else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                blocks.append(.bullet(String(trimmed.dropFirst(2))))
            } else if trimmed.hasPrefix("• ") {
                blocks.append(.bullet(String(trimmed.dropFirst(2))))
            }
            // Numbered list
            else if let dotSpace = trimmed.range(of: #"^\d+\.\s"#, options: .regularExpression) {
                let num = Int(trimmed.prefix(while: { $0.isNumber })) ?? 1
                let content = String(trimmed[dotSpace.upperBound...])
                blocks.append(.numbered(number: num, text: content))
            }
            // Paragraph
            else {
                blocks.append(.paragraph(trimmed))
            }
            
            i += 1
        }
        
        return blocks
    }
}

enum MarkdownBlock {
    case heading1(String)
    case heading2(String)
    case heading3(String)
    case paragraph(String)
    case bullet(String)
    case numbered(number: Int, text: String)
    case blockquote(String)
    case task(text: String, done: Bool)
    case separator
}

// Flow layout for tags
struct FlowLayout: Layout {
    let spacing: CGFloat
    
    init(spacing: CGFloat = 8) {
        self.spacing = spacing
    }
    
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = FlowResult(in: proposal.replacingUnspecifiedDimensions().width, subviews: subviews, spacing: spacing)
        return result.size
    }
    
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = FlowResult(in: bounds.width, subviews: subviews, spacing: spacing)
        for (index, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: bounds.minX + result.positions[index].x, y: bounds.minY + result.positions[index].y), proposal: ProposedViewSize(result.sizes[index]))
        }
    }
    
    struct FlowResult {
        let size: CGSize
        let positions: [CGPoint]
        let sizes: [CGSize]
        
        init(in maxWidth: CGFloat, subviews: LayoutSubviews, spacing: CGFloat) {
            var positions: [CGPoint] = []
            var sizes: [CGSize] = []
            var currentPosition = CGPoint.zero
            var lineHeight: CGFloat = 0
            var maxX: CGFloat = 0
            
            for subview in subviews {
                let ideal = subview.sizeThatFits(.unspecified)
                let availableWidth = maxWidth.isFinite ? max(0, maxWidth) : ideal.width
                let subviewSize = subview.sizeThatFits(
                    ProposedViewSize(width: min(ideal.width, availableWidth), height: nil))
                sizes.append(subviewSize)
                
                if currentPosition.x + subviewSize.width > maxWidth && currentPosition.x > 0 {
                    currentPosition.x = 0
                    currentPosition.y += lineHeight + spacing
                    lineHeight = 0
                }
                
                positions.append(currentPosition)
                currentPosition.x += subviewSize.width + spacing
                lineHeight = max(lineHeight, subviewSize.height)
                maxX = max(maxX, currentPosition.x - spacing)
            }
            
            self.positions = positions
            self.sizes = sizes
            self.size = CGSize(width: maxX, height: currentPosition.y + lineHeight)
        }
    }
}

struct GuidesShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

#Preview {
    GuidesView()
        .environmentObject(AppContainer())
        .environmentObject(AppLockManager())
}
