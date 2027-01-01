//
//  SweezyApp.swift
//  sweezy
//
//  Created by Vladyslav Katash on 14.10.2025.
//

import SwiftUI
#if canImport(GoogleSignIn)
import GoogleSignIn
#endif

@main
struct SweezyApp: App {
    @UIApplicationDelegateAdaptor(SweezyAppDelegate.self) private var appDelegate
    @StateObject private var appContainer: AppContainer
    @StateObject private var themeManager: ThemeManager
    @StateObject private var lockManager: AppLockManager
    @StateObject private var sessionManager: SessionManager
    private static let appStartTime: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()
    
    init() {
        // We must build the object graph here so SessionManager can reference the same lockManager instance.
        let appContainer = AppContainer()
        let themeManager = ThemeManager()
        let lockManager = AppLockManager()
        _appContainer = StateObject(wrappedValue: appContainer)
        _themeManager = StateObject(wrappedValue: themeManager)
        _lockManager = StateObject(wrappedValue: lockManager)
        _sessionManager = StateObject(wrappedValue: SessionManager(lockManager: lockManager))

        AppLogger.debug("SweezyApp init started")
    }
    
    var body: some Scene {
        WindowGroup {
            MainAppContent()
                .environmentObject(appContainer)
                .environmentObject(appContainer.accountManager)
                .environmentObject(appContainer.appointmentRepository)
                .environmentObject(themeManager)
                .environmentObject(lockManager)
                .environmentObject(sessionManager)
                .onAppear {
                    AppLogger.ui("App UI appeared")
                    lockManager.loadBiometryType()
                    
                    AppReviewManager.recordFirstLaunchIfNeeded()
                    
                    // Start crash reporter (no-op if SDK absent)
                    appContainer.crashReporter.start()
                    appContainer.crashReporter.setUser(
                        id: KeychainStore.get("user_id"),
                        email: nil,
                        username: nil
                    )
                    
                    // Performance monitor (opt-in analytics only; it runs a display link) + TTI
                    if AnalyticsConsentStore.isGranted {
                        appContainer.performanceMonitor.start()
                    }
                    let tti = (CFAbsoluteTimeGetCurrent() - SweezyApp.appStartTime) * 1000
                    appContainer.telemetry.info("tti", source: "startup", message: nil, meta: ["ms": String(format: "%.0f", tti)])
                }
        }
    }
}

/// Main content view that shows the appropriate screen based on app state
struct MainAppContent: View {
    @EnvironmentObject private var appContainer: AppContainer
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var lockManager: AppLockManager
    @EnvironmentObject private var sessionManager: SessionManager
    @Environment(\.scenePhase) private var scenePhase
    
    @State private var showGlobalReset: Bool = false
    @State private var resetToken: String? = nil
    @State private var showPostOnboardingAuthEntry: Bool = false
    @State private var deepLinkedConversation: ChatConversation?
    @State private var pendingAuthenticatedDeepLink: DeepLink?
    /// The sign-in is open because of that link, not because of the first start.
    @State private var asksToSignInForLink = false
    /// A link that came while the app was locked. Its page would open above the lock.
    @State private var lockedLink: DeepLink?
    
    var body: some View {
        ZStack {
            if isCityDesignUITest {
                cityDesignPreview
            } else if isArticleLayoutUITest {
                JourneyGuideArticleView(guide: Self.articleLayoutFixture)
            } else if isDiscoveryUITest {
                NavigationStack { SwissDiscoveryView() }
            } else if isTripPlannerUITest {
                SwissTripPlannerView()
            } else if isSuggestPlaceUITest {
                SuggestPlaceView()
            } else if let chatUITest {
                chatUITest
            } else if let jobsUITest {
                jobsUITest
            } else if let businessScreen = businessUITestScreen {
                BusinessUITestHost(screen: businessScreen)
            } else if isCareerHubUITest || isJobsGateUITest {
                JobsView()
            } else if isCareerToolsUITest {
                JourneyDirectoryView(requestedSection: .tools, routeID: UUID())
            } else if isPublicProfileUITest {
                publicProfileSample
            } else if isFriendsUITest {
                FriendNetworkView()
            } else if let createListingType = createListingUITestType {
                CreateListingView(listingType: createListingType)
            } else if isNetworkUITest || isNetworkGateUITest {
                ProfessionalNetworkView()
            } else if isPaywallScreenshot {
                SubscriptionView(source: .profile)
            } else if isCVGateScreenshot {
                Color(red: 0.025, green: 0.03, blue: 0.028).ignoresSafeArea()
                CVPlusGateSheet(freeActionsUsed: 3, openPlus: {}, dismiss: {})
                    .frame(maxHeight: .infinity, alignment: .bottom)
            } else if isEmailVerificationUITest {
                EmailVerificationSheet(initialEmail: "olena.kovalenko@email.com")
            } else {
                Group {
                    if appContainer.isOnboardingCompleted {
                        // IMPORTANT (App Store 5.1.1):
                        // Do NOT force account creation on launch.
                        // Guest users can access all public (non-account-based) content from the main app.
                        VStack(spacing: 0) {
                            OfflineBanner()
                            ChatPlayerBar { handleDeepLink(.chat(id: $0)) }
                            AppModeShell()
                        }
                    } else {
                        OnboardingViewRedesigned()
                    }
                }
                .blur(radius: shouldShowLockOverlay ? 3 : 0)
                .disabled(shouldShowLockOverlay)
            }
            
            if shouldShowLockOverlay {
                LockScreenOverlay()
                    .environmentObject(lockManager)
            }
        }
        .preferredColorScheme(themeManager.colorScheme)
        .environment(\.locale, appContainer.currentLocale)
        .onChange(of: scenePhase) { _, phase in
            handleScenePhaseChange(phase)
        }
        .onOpenURL { url in
            #if canImport(GoogleSignIn)
            if GIDSignIn.sharedInstance.handle(url) {
                return
            }
            #endif
            DeepLinkService.shared.handle(url: url)
        }
        .handleDeepLinks { link in
            handleDeepLink(link)
        }
        .sheet(isPresented: $showGlobalReset) {
            PasswordResetSheet(initialEmail: lockManager.userEmail, initialToken: resetToken)
        }
        .fullScreenCover(isPresented: $showPostOnboardingAuthEntry) {
            AuthEntryView(
                showsCloseButton: false,
                onComplete: {
                    appContainer.markInitialAuthChoiceCompleted()
                    asksToSignInForLink = false
                    showPostOnboardingAuthEntry = false
                    // This also runs a moment before the session is there. Only somebody who stays a guest drops the link.
                    Task { if !sessionManager.isAuthenticated { pendingAuthenticatedDeepLink = nil } }
                }
            )
            .environment(\.locale, appContainer.currentLocale)
            .environmentObject(appContainer)
            .environmentObject(lockManager)
            .environmentObject(sessionManager)
        }
        .fullScreenCover(item: $deepLinkedConversation) { conversation in
            ChatConversationView(conversation: conversation)
                .environmentObject(appContainer)
        }
        .onAppear {
            updatePostOnboardingAuthPresentation()
            Task {
                await refreshRetentionLoopsOnActive()
                await startAccountServicesIfNeeded()
            }
        }
        .onChange(of: appContainer.isOnboardingCompleted) { _, _ in
            updatePostOnboardingAuthPresentation()
            Task {
                await refreshRetentionLoopsOnActive()
            }
        }
        // The plan and its reminders belong to the account. The stores reload in the same turn, so the task comes after them.
        .onReceive(NotificationCenter.default.publisher(for: .accountScopeDidChange).receive(on: DispatchQueue.main)) { _ in
            Task { await refreshRetentionLoopsOnActive() }
        }
        .onChange(of: shouldShowLockOverlay) { _, isLocked in
            guard !isLocked, let link = lockedLink else { return }
            lockedLink = nil
            handleDeepLink(link)
        }
        .onChange(of: appContainer.shouldPresentInitialAuthEntry) { _, _ in
            updatePostOnboardingAuthPresentation()
        }
        .onChange(of: appContainer.hasCompletedInitialAuthChoice) { _, _ in
            updatePostOnboardingAuthPresentation()
        }
        .onChange(of: lockManager.isRegistered) { _, _ in
            updatePostOnboardingAuthPresentation()
        }
        .onChange(of: sessionManager.isAuthenticated) { _, authenticated in
            updatePostOnboardingAuthPresentation()
            Task {
                if authenticated {
                    // The link goes first: on a slow network the services take long. The sign-in needs a moment to leave
                    // the screen, or iOS drops the page that follows it.
                    if let pendingLink = pendingAuthenticatedDeepLink {
                        pendingAuthenticatedDeepLink = nil
                        try? await Task.sleep(for: .milliseconds(800))
                        handleDeepLink(pendingLink)
                    }
                    await startAccountServicesIfNeeded()
                } else {
                    appContainer.chatStore.stop()
                }
            }
        }
    }
    
    private var shouldShowLockOverlay: Bool {
        lockManager.biometricsEnabled && lockManager.isLocked
    }

    private var isEmailVerificationUITest: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["UITESTS"] == "1" &&
            ProcessInfo.processInfo.arguments.contains("--ui-test-email-verification")
        #else
        false
        #endif
    }

    private var isPaywallScreenshot: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "screenshotPaywall")
        #else
        false
        #endif
    }

    private var isCVGateScreenshot: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "screenshotCVGate")
        #else
        false
        #endif
    }

    // Read-only UI fixtures use the real forms and never submit their contents.
    private var isCityDesignUITest: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["UITESTS"] == "1" &&
            ProcessInfo.processInfo.arguments.contains("--ui-test-city-form")
        #else
        false
        #endif
    }

    @ViewBuilder
    private var cityDesignPreview: some View {
        #if DEBUG
        let page = ProcessInfo.processInfo.environment["CITY_TEST_PAGE"] ?? "listing"
        NavigationStack {
            Group {
                switch page {
                case "event": CreateEventView()
                case "myevents": MyEventsView(sample: EventListing.samples())
                case "noevents": MyEventsView(sample: [])
                case "mylistings": MyListingsView(sample: ServiceListing.samples())
                case "nolistings": MyListingsView(sample: [])
                case "templates": TemplatesView()
                case "checklists": ChecklistsView()
                case "roadmap": MountainRoadmapView()
                case "appointments": AppointmentsView()
                case "language": TrainerHomeView()
                default: CreateListingView()
                }
            }
            .accessibilityIdentifier("city.form." + page)
        }
        #else
        EmptyView()
        #endif
    }

    private var isArticleLayoutUITest: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("--ui-test-article-layout")
        #else
        false
        #endif
    }

    private var isCareerHubUITest: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["UITESTS"] == "1" &&
            ProcessInfo.processInfo.arguments.contains("--ui-test-career-hub")
        #else
        false
        #endif
    }

    private var isDiscoveryUITest: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["UITESTS"] == "1" &&
            ProcessInfo.processInfo.arguments.contains("--ui-test-discovery")
        #else
        false
        #endif
    }

    private var chatUITest: AnyView? {
        #if DEBUG
        ChatUITestHost.requested.map { AnyView(ChatUITestHost(screen: $0)) }
            ?? TrainerUITestHost.requested.map { AnyView(TrainerUITestHost(screen: $0)) }
        #else
        nil
        #endif
    }

    private var jobsUITest: AnyView? {
        #if DEBUG
        JobsUITestHost.requested.map { AnyView(JobsUITestHost(screen: $0)) }
        #else
        nil
        #endif
    }

    private var businessUITestScreen: BusinessUITestHost.Screen? {
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        let arguments = ProcessInfo.processInfo.arguments
        guard environment["UITESTS"] == "1" else { return nil }
        if arguments.contains("--ui-test-business-onboarding") { return .onboarding }
        if arguments.contains("--ui-test-business-registration") { return .registration }
        if arguments.contains("--ui-test-business-plans") { return .plans }
        if arguments.contains("--ui-test-business-service") { return .service }
        if arguments.contains("--ui-test-business-form"), let name = environment["UITEST_FORM"] { return .form(name) }
        if arguments.contains("--ui-test-business-dashboard") { return .dashboard }
        if arguments.contains("--ui-test-business-page"), let id = environment["UITEST_BUSINESS_ID"] { return .page(id) }
        return nil
        #else
        return nil
        #endif
    }

    private var isSuggestPlaceUITest: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["UITESTS"] == "1" &&
            ProcessInfo.processInfo.arguments.contains("--ui-test-suggest-place")
        #else
        false
        #endif
    }

    private var isTripPlannerUITest: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["UITESTS"] == "1" &&
            ProcessInfo.processInfo.arguments.contains("--ui-test-trip-planner")
        #else
        false
        #endif
    }

    private var isJobsGateUITest: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["UITESTS"] == "1" &&
            ProcessInfo.processInfo.arguments.contains("--ui-test-jobs-gate")
        #else
        false
        #endif
    }

    private var isNetworkUITest: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["UITESTS"] == "1" &&
            ProcessInfo.processInfo.arguments.contains("--ui-test-network")
        #else
        false
        #endif
    }

    private var isNetworkGateUITest: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["UITESTS"] == "1" &&
            ProcessInfo.processInfo.arguments.contains("--ui-test-network-gate")
        #else
        false
        #endif
    }

    private var isCareerToolsUITest: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["UITESTS"] == "1" &&
            ProcessInfo.processInfo.arguments.contains("--ui-test-career-tools")
        #else
        false
        #endif
    }

    private var createListingUITestType: ListingType? {
        #if DEBUG
        guard ProcessInfo.processInfo.environment["UITESTS"] == "1" else { return nil }
        if ProcessInfo.processInfo.arguments.contains("--ui-test-create-service") { return .service }
        if ProcessInfo.processInfo.arguments.contains("--ui-test-create-item") { return .item }
        return nil
        #else
        nil
        #endif
    }

    private var isPublicProfileUITest: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["UITESTS"] == "1" &&
            ProcessInfo.processInfo.arguments.contains("--ui-test-public-profile")
        #else
        false
        #endif
    }

    @ViewBuilder
    private var publicProfileSample: some View {
        #if DEBUG
        PublicProfileView(sample: .sample())
        #endif
    }

    private var isFriendsUITest: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("--preview-friends-people") ||
            (ProcessInfo.processInfo.environment["UITESTS"] == "1" &&
            (ProcessInfo.processInfo.arguments.contains("--ui-test-friends") ||
             ProcessInfo.processInfo.arguments.contains("--ui-test-friends-gate") ||
             ProcessInfo.processInfo.arguments.contains("--ui-test-friends-profile") ||
             ProcessInfo.processInfo.arguments.contains("--ui-test-friends-editor")))
        #else
        false
        #endif
    }

    private static let articleLayoutFixture = Guide(
        title: "Grundlagen der Krankenversicherung in der Schweiz",
        summary: "Verständliche Orientierung zu Versicherung, Franchise und kantonalen Verfahren.",
        bodyMarkdown: """
        # Krankenversicherung verstehen

        Die Grundversicherung ist obligatorisch. Wählen Sie eine Franchise, die zu Ihrem Budget passt, und prüfen Sie auf der Kantonsseite, ob Sie Anspruch auf Prämienverbilligung haben.

        ## Education System in Switzerland

        Education is free and compulsory for children aged 4–15. Requirements and procedures may differ between cantons and personal situations.

        > Important: Check current requirements with your canton before submitting documents.

        - Krankenversicherung: Auswahl und Optimierung
        - Kindergarten und Primarschule
        """,
        category: .insurance,
        isNew: true,
        estimatedReadingTime: 6,
        language: "de",
        verifiedAt: Date(),
        source: "https://www.ch.ch/en/insurance/health-insurance/",
        sourceTitle: "ch.ch — Health insurance",
        heroImage: "swiss-moment-luzern"
    )
    
    private func handleScenePhaseChange(_ phase: ScenePhase) {
        switch phase {
        case .background:
            lockManager.appDidEnterBackground()
            // Session lifecycle for opt-in telemetry and Apple Ads attribution retries; the display
            // link must not keep running in the background.
            appContainer.telemetry.appDidEnterBackground()
            appContainer.performanceMonitor.stop()
            WidgetBridge.update(from: appContainer)
            Task {
                await scheduleRetentionLoopsOnBackground()
            }
        case .inactive:
            // Temporary interruptions (Control Center, system alerts, biometric
            // prompts) must not lock or disable the app. A subsequent real
            // background transition is the only event that arms app lock.
            break
        case .active:
            lockManager.appDidBecomeActive()
            appContainer.telemetry.appDidBecomeActive()
            WidgetBridge.update(from: appContainer)
            if AnalyticsConsentStore.isGranted {
                appContainer.performanceMonitor.start()
            }
            Task { await PushRelease.retry() }
            Task {
                await refreshRetentionLoopsOnActive()
                await startAccountServicesIfNeeded()
                appContainer.chatStore.reconnect()
            }
        @unknown default:
            break
        }
    }
    
    private func handleDeepLink(_ link: DeepLink) {
        guard !shouldShowLockOverlay else {
            lockedLink = link
            return
        }
        switch link {
        case .passwordReset(let token):
            resetToken = token
            showGlobalReset = true
        case _ where link.needsAccount && !sessionManager.isAuthenticated:
            pendingAuthenticatedDeepLink = link
            asksToSignInForLink = true
            showPostOnboardingAuthEntry = true
        case .chat(let id):
            Task {
                await appContainer.chatStore.start()
                guard let conversation = await appContainer.chatStore.conversation(id: id) else {
                    // Without internet, or when the talk is gone, the list is the closest page.
                    deepLinkedConversation = nil
                    DeepLinkService.shared.waiting = .chats
                    return
                }
                // An open chat changes in its place. Above any other page it needs a place of its own.
                let surroundings = PageOnTop.Surroundings(
                    appContainer: appContainer, themeManager: themeManager, lockManager: lockManager, sessionManager: sessionManager
                )
                let isOnTop = deepLinkedConversation == nil
                    && PageOnTop.show("chat \(id)", fullScreen: true, in: surroundings) { ChatConversationView(conversation: conversation) }
                if !isOnTop { deepLinkedConversation = conversation }
            }
        default:
            Task {
                // An open chat lies above everything else, and iOS shows no page behind it. What was typed stays in the store.
                if deepLinkedConversation != nil {
                    deepLinkedConversation = nil
                    try? await Task.sleep(for: .milliseconds(500))
                }
                DeepLinkService.shared.waiting = link
            }
        }
    }

    private func startAccountServicesIfNeeded() async {
        guard sessionManager.isAuthenticated else { return }
        await SubscriptionManager.shared.load()
        // Starts the business transaction listener so interrupted boosts/plans get credited, and looks once
        // for plans that were bought with a code in the App Store. Says nothing when there is nothing.
        Task { await BusinessStoreManager.shared.checkAtStart() }
        await appContainer.chatStore.start()
        if NotificationPreference.isEnabled {
            await SweezyAppDelegate.registerForChatPush()
        }
    }

    private func updatePostOnboardingAuthPresentation() {
        guard !isEmailVerificationUITest else {
            showPostOnboardingAuthEntry = false
            return
        }
        showPostOnboardingAuthEntry =
            (asksToSignInForLink || (appContainer.shouldPresentInitialAuthEntry && !lockManager.isRegistered)) &&
            !sessionManager.isAuthenticated
    }

    private func refreshRetentionLoopsOnActive() async {
        guard appContainer.isOnboardingCompleted else { return }

        await ensureFirstWeekChecklistSeeded()

        let notificationService = appContainer.notificationService
        await cancelReengagementNotifications(using: notificationService)

        guard notificationService.isAuthorized else { return }
        _ = await appContainer.firstWeekService.scheduleReminders(using: notificationService)
    }

    private func scheduleRetentionLoopsOnBackground() async {
        guard appContainer.isOnboardingCompleted else { return }

        await ensureFirstWeekChecklistSeeded()

        let notificationService = appContainer.notificationService
        await cancelReengagementNotifications(using: notificationService)

        guard notificationService.isAuthorized else { return }
        // Steps ticked off just now must not be in tomorrow's reminder.
        _ = await appContainer.firstWeekService.scheduleReminders(using: notificationService)

        for day in await configuredReengagementDays() {
            _ = await notificationService.scheduleReengageReminder(afterDays: day)
        }
    }

    private func ensureFirstWeekChecklistSeeded() async {
        guard appContainer.firstWeekService.tasks.isEmpty,
              let profile = appContainer.userProfile else { return }

        appContainer.firstWeekService.generateTasks(for: profile)
    }

    private func configuredReengagementDays() async -> [Int] {
        if let remoteConfig = await appContainer.remoteConfigService.getRemoteConfig(),
           let days = remoteConfig.reengageDays?
            .filter({ $0 > 0 })
            .sorted(),
           !days.isEmpty {
            return Array(Set(days)).sorted()
        }

        return [7, 14, 30]
    }

    private func cancelReengagementNotifications(using notificationService: any NotificationServiceProtocol) async {
        let pendingNotifications = await notificationService.getPendingNotifications()
        for request in pendingNotifications {
            let type = request.content.userInfo["type"] as? String
            if type == "reengage" || request.identifier.hasPrefix("reengage_") {
                notificationService.cancelNotification(with: request.identifier)
            }
        }
    }
}
