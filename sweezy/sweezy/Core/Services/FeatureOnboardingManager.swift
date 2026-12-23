//
//  FeatureOnboardingManager.swift
//  sweezy
//
//  Tracks which feature onboarding screens the user has seen.
//

import Foundation
import SwiftUI

/// Identifies features that have contextual onboarding
enum OnboardingFeature: String, CaseIterable {
    case dovidnyk = "feature.dovidnyk"
    case calculator = "feature.calculator"
    case roadmap = "feature.roadmap"
    case checklists = "feature.checklists"
    case guides = "feature.guides"
    case map = "feature.map"
    case marketplace = "feature.marketplace"
    case jobs = "feature.jobs"
    case templates = "feature.templates"
    case settings = "feature.settings"
    case appointments = "feature.appointments"
    case subscription = "feature.subscription"
    case news = "feature.news"
    case gamification = "feature.gamification"
    case cvBuilder = "feature.cv_builder"
    case people = "feature.people"
    
    /// UserDefaults key for tracking if this onboarding was shown
    var seenKey: String { AccountScopedStorage.namespaced("onboarding.seen.\(rawValue)") }
    
    /// Version key - increment to re-show onboarding after major updates
    var versionKey: String { AccountScopedStorage.namespaced("onboarding.version.\(rawValue)") }
    
    /// Current onboarding version (increment to trigger "What's New")
    var currentVersion: Int {
        4
    }
}

/// Manages feature onboarding state
@MainActor
final class FeatureOnboardingManager: ObservableObject {
    static let shared = FeatureOnboardingManager()
    
    private let defaults = UserDefaults.standard
    
    private init() {}

    /// Interface tests go straight to the screens.
    static var skipsIntros: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("--skip-feature-onboarding")
        #else
        return false
        #endif
    }
    
    /// Check if onboarding should be shown for a feature
    func shouldShowOnboarding(for feature: OnboardingFeature) -> Bool {
        if Self.skipsIntros { return false }
        let seenVersion = defaults.integer(forKey: feature.versionKey)
        return seenVersion < feature.currentVersion
    }
    
    /// Mark onboarding as seen for a feature
    func markAsSeen(_ feature: OnboardingFeature) {
        defaults.set(feature.currentVersion, forKey: feature.versionKey)
        defaults.set(true, forKey: feature.seenKey)
    }
    
    /// Reset onboarding for a feature (for testing)
    func reset(_ feature: OnboardingFeature) {
        defaults.removeObject(forKey: feature.versionKey)
        defaults.removeObject(forKey: feature.seenKey)
    }
    
    /// Reset all feature onboarding
    func resetAll() {
        OnboardingFeature.allCases.forEach { reset($0) }
    }
}

// MARK: - Onboarding Content Model

/// A single slide in the onboarding carousel
struct OnboardingSlide: Identifiable {
    let id = UUID()
    let icon: String
    let iconColor: Color
    let title: String
    let description: String
}

/// Content configuration for feature onboarding
struct FeatureOnboardingContent {
    let feature: OnboardingFeature
    let slides: [OnboardingSlide]
    let buttonTitle: String
    
    /// Single-slide convenience initializer
    init(feature: OnboardingFeature, icon: String, iconColor: Color = Theme.Colors.accentTurquoise, title: String, description: String, buttonTitle: String = "onboarding.understood".localized) {
        self.feature = feature
        self.slides = [OnboardingSlide(icon: icon, iconColor: iconColor, title: title, description: description)]
        self.buttonTitle = buttonTitle
    }
    
    /// Multi-slide initializer
    init(feature: OnboardingFeature, slides: [OnboardingSlide], buttonTitle: String = "onboarding.understood".localized) {
        self.feature = feature
        self.slides = slides
        self.buttonTitle = buttonTitle
    }
}

// MARK: - Predefined Onboarding Content

extension FeatureOnboardingContent {
    
    static let dovidnyk = FeatureOnboardingContent(
        feature: .dovidnyk,
        slides: [
            OnboardingSlide(
                icon: "book.fill",
                iconColor: Theme.Colors.accentTurquoise,
                title: "onboarding.dovidnyk.title".localized,
                description: "onboarding.dovidnyk.description".localized
            ),
            OnboardingSlide(
                icon: "checklist",
                iconColor: Theme.Colors.accentCoral,
                title: "onboarding.dovidnyk.checklists.title".localized,
                description: "onboarding.dovidnyk.checklists.description".localized
            )
        ]
    )
    
    static let people = FeatureOnboardingContent(
        feature: .people,
        slides: [
            OnboardingSlide(
                icon: "person.2.fill",
                iconColor: Theme.Colors.accentTurquoise,
                title: "onboarding.people.title".localized,
                description: "onboarding.people.description".localized
            ),
            OnboardingSlide(
                icon: "calendar.badge.plus",
                iconColor: Theme.Colors.accentCoral,
                title: "onboarding.people.events.title".localized,
                description: "onboarding.people.events.description".localized
            )
        ]
    )

    static let calculator = FeatureOnboardingContent(
        feature: .calculator,
        icon: "function",
        iconColor: Theme.Colors.info,
        title: "onboarding.calculator.title".localized,
        description: "onboarding.calculator.description".localized
    )
    
    static let roadmap = FeatureOnboardingContent(
        feature: .roadmap,
        slides: [
            OnboardingSlide(
                icon: "mountain.2.fill",
                iconColor: Theme.Colors.accentTurquoise,
                title: "onboarding.roadmap.title".localized,
                description: "onboarding.roadmap.description".localized
            ),
            OnboardingSlide(
                icon: "star.fill",
                iconColor: Theme.Colors.accent,
                title: "onboarding.roadmap.xp.title".localized,
                description: "onboarding.roadmap.xp.description".localized
            )
        ]
    )
    
    static let map = FeatureOnboardingContent(
        feature: .map,
        icon: "map.fill",
        iconColor: Theme.Colors.success,
        title: "onboarding.map.title".localized,
        description: "onboarding.map.description".localized
    )

    static let marketplace = FeatureOnboardingContent(
        feature: .marketplace,
        slides: [
            OnboardingSlide(
                icon: "storefront.fill",
                iconColor: Theme.Colors.primary,
                title: "onboarding.marketplace.title".localized,
                description: "onboarding.marketplace.description".localized
            ),
            OnboardingSlide(
                icon: "calendar.badge.plus",
                iconColor: Theme.Colors.accentTurquoise,
                title: "onboarding.events.title".localized,
                description: "onboarding.events.description".localized
            )
        ]
    )
    
    static let jobs = FeatureOnboardingContent(
        feature: .jobs,
        icon: "briefcase.fill",
        iconColor: Theme.Colors.primary,
        title: "onboarding.jobs.title".localized,
        description: "onboarding.jobs.description".localized
    )
    
    static let templates = FeatureOnboardingContent(
        feature: .templates,
        icon: "doc.text.fill",
        iconColor: Theme.Colors.warning,
        title: "onboarding.templates.title".localized,
        description: "onboarding.templates.description".localized
    )

    static let settings = FeatureOnboardingContent(
        feature: .settings,
        icon: "gearshape.fill",
        iconColor: Theme.Colors.accentTurquoise,
        title: "onboarding.settings.title".localized,
        description: "onboarding.settings.description".localized
    )

    static let appointments = FeatureOnboardingContent(
        feature: .appointments,
        icon: "calendar.badge.clock",
        iconColor: Theme.Colors.info,
        title: "onboarding.appointments.title".localized,
        description: "onboarding.appointments.description".localized
    )

    static let subscription = FeatureOnboardingContent(
        feature: .subscription,
        icon: "crown.fill",
        iconColor: Theme.Colors.accent,
        title: "onboarding.subscription.title".localized,
        description: "onboarding.subscription.description".localized
    )

    static let news = FeatureOnboardingContent(
        feature: .news,
        icon: "newspaper.fill",
        iconColor: Theme.Colors.accentCoral,
        title: "onboarding.news.title".localized,
        description: "onboarding.news.description".localized
    )

    static let gamification = FeatureOnboardingContent(
        feature: .gamification,
        icon: "trophy.fill",
        iconColor: Theme.Colors.success,
        title: "onboarding.gamification.title".localized,
        description: "onboarding.gamification.description".localized
    )

    static let cvBuilder = FeatureOnboardingContent(
        feature: .cvBuilder,
        icon: "doc.badge.person.crop",
        iconColor: Theme.Colors.primary,
        title: "onboarding.cv.title".localized,
        description: "onboarding.cv.description".localized
    )
}
