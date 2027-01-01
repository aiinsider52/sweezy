//
//  AppContainer.swift
//  sweezy
//
//  Created by Vladyslav Katash on 14.10.2025.
//

import SwiftUI
import Combine
import CryptoKit

/// Main dependency injection container for the app
/// Uses lazy initialization for heavy services to prevent blocking app startup
@MainActor
class AppContainer: ObservableObject {
    // MARK: - Services (lightweight - safe to init immediately)
    let accountManager: AccountManager
    let errorHandler: ErrorHandlingService
    let userStats: UserStatsService
    let localizationService: any LocalizationServiceProtocol
    let gamification: GamificationService
    let analytics: AnalyticsService
    let lifeAdmin: LifeAdminService
    let savedItems: SavedItemsService
    let chatStore: ChatStore
    lazy var roadmapSync: RoadmapSyncService = RoadmapSyncService(app: self)
    let telemetry: TelemetryService
    lazy var performanceMonitor: PerformanceMonitorService = PerformanceMonitorService(telemetry: telemetry)
    
    // MARK: - Services (lazy - initialized on first access to avoid blocking startup)
    private var _contentService: ContentService?
    var contentService: any ContentServiceProtocol {
        if _contentService == nil {
            // We control loading manually to respect current locale
            _contentService = ContentService(bundle: .main, autoLoad: false)
        }
        return _contentService!
    }
    
    private var _locationService: LocationService?
    var locationService: any LocationServiceProtocol {
        if _locationService == nil {
            let service = LocationService()
            // The service reports the same permission again and again. Only news is worth drawing the screens anew.
            service.$currentLocation.removeDuplicates().dropFirst().map { _ in }
                .merge(
                    with: service.$authorizationStatus.removeDuplicates().dropFirst().map { _ in },
                    service.$isLocationEnabled.removeDuplicates().dropFirst().map { _ in }
                )
                .sink { [weak self] in self?.objectWillChange.send() }
                .store(in: &cancellables)
            _locationService = service
        }
        return _locationService!
    }
    
    private var _notificationService: NotificationService?
    var notificationService: any NotificationServiceProtocol {
        if _notificationService == nil {
            let service = NotificationService()
            service.setupNotificationCategories()
            _notificationService = service
        }
        return _notificationService!
    }

    private var _appointmentRepository: AppointmentRepository?
    var appointmentRepository: AppointmentRepository {
        if _appointmentRepository == nil {
            _appointmentRepository = AppointmentRepository(notificationService: notificationService)
        }
        return _appointmentRepository!
    }
    
    private var _remoteConfigService: RemoteConfigService?
    var remoteConfigService: any RemoteConfigServiceProtocol {
        if _remoteConfigService == nil {
            let service = RemoteConfigService()
            _remoteConfigService = service
        }
        return _remoteConfigService!
    }
    
    private var _firstWeekService: FirstWeekChecklistService?
    var firstWeekService: FirstWeekChecklistService {
        if _firstWeekService == nil {
            _firstWeekService = FirstWeekChecklistService()
        }
        return _firstWeekService!
    }
    
    private var _roadmapProgress: RoadmapProgressService?
    var roadmapProgress: RoadmapProgressService {
        if _roadmapProgress == nil {
            _roadmapProgress = RoadmapProgressService()
        }
        return _roadmapProgress!
    }
    
    private var _crashReporter: CrashReporterService?
    var crashReporter: CrashReporterService {
        if _crashReporter == nil {
            _crashReporter = CrashReporterService()
        }
        return _crashReporter!
    }
    
    // MARK: - State
    @Published var isOnboardingCompleted: Bool
    @Published var hasCompletedInitialAuthChoice: Bool
    @Published var shouldPresentInitialAuthEntry: Bool
    @Published var currentLocale: Locale
    @Published var userProfile: UserProfile?
    
    private var cancellables = Set<AnyCancellable>()
    private var hasStartedInitialContentLoad = false
    /// The profile as it lies in the protected file, and whose it is.
    private var storedProfile: (key: String, data: Data)?
    private var countrySync: Task<Void, Never>?
    
    init() {
        // Initialize only lightweight services synchronously
        self.accountManager = AccountManager()
        self.errorHandler = ErrorHandlingService()
        self.userStats = UserStatsService()
        self.localizationService = LocalizationService()
        self.gamification = GamificationService()
        let telemetry = TelemetryService()
        self.telemetry = telemetry
        self.analytics = AnalyticsService(telemetry: telemetry)
        self.lifeAdmin = LifeAdminService()
        self.savedItems = SavedItemsService()
        self.chatStore = ChatStore()
        
        // Configure a modest URLCache to improve offline behavior
        let mem = 50 * 1024 * 1024 // 50 MB
        let disk = 150 * 1024 * 1024 // 150 MB
        URLCache.shared = URLCache(memoryCapacity: mem, diskCapacity: disk)
        Task.detached(priority: .utility) { APIClient.forgetOldCachedAnswers() }
        
        // Initialize state from UserDefaults (fast)
        let launchArguments = ProcessInfo.processInfo.arguments
        if launchArguments.contains("--reset-ui-test-state") {
            [
                "onboarding_completed",
                "initial_auth_choice_completed",
                "pending_initial_auth_entry",
                "selected_locale",
                "preferredLanguage",
                "userName",
                "userEmail",
                "isRegistered",
                "biometricsEnabled"
            ].forEach(UserDefaults.standard.removeObject(forKey:))
            KeychainStore.delete("access_token")
            KeychainStore.delete("refresh_token")
            KeychainStore.delete("user_id")
        } else if launchArguments.contains("--reset-onboarding") {
            UserDefaults.standard.removeObject(forKey: "onboarding_completed")
        }
        self.isOnboardingCompleted = UserDefaults.standard.bool(forKey: "onboarding_completed")
        self.hasCompletedInitialAuthChoice = UserDefaults.standard.bool(forKey: "initial_auth_choice_completed")
        self.shouldPresentInitialAuthEntry = UserDefaults.standard.bool(forKey: "pending_initial_auth_entry")
        
        // Prefer previously selected locale, otherwise **always default to Ukrainian**.
        // We intentionally do NOT follow system language so that:
        // - First launch: все контенты и UI будут українською
        // - Only after explicit language selection in onboarding мы змінюємо мову
        self.currentLocale = AppLanguage.current.locale
        // Keep localization service in sync with the same initial locale
        self.localizationService.setLocale(self.currentLocale)
        
        // Load the protected, account-scoped profile (with one-time soft migration).
        loadUserProfileForCurrentScope()
        configureCountryScope(userProfile)
        keepPermitDateInProfile()
        lifeAdmin.prepareDocuments(for: userProfile)
        
        setupBindings()
        syncCountryContext(of: userProfile)
        if AppLanguage(identifier: currentLocale.identifier) != .uk {
            // Saved plan tasks are looked up here to be shown in the language of now. Reading three
            // text tables takes a while, so it starts before a screen asks.
            Task.detached(priority: .userInitiated) { _ = LocalizationBundleProvider.keysByTranslation }
        }
        
        // Onboarding does not consume the content catalog. Deferring its many
        // network requests and JSON files keeps first-launch controls responsive,
        // especially on older devices.
        if isOnboardingCompleted {
            startInitialContentLoadIfNeeded()
            _ = roadmapSync
        }
        
        // App started
        telemetry.info("app_started", source: "app", message: "AppContainer initialized")
    }
    
    private func setupBindings() {
        // Forward nested store changes so screens observing AppContainer refresh immediately.
        lifeAdmin.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        // Screens that show the number of unread messages. Every other change of a chat stays inside the chat.
        chatStore.$unreadCount
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        savedItems.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        // Save locale changes
        $currentLocale
            .dropFirst() // Skip initial value
            .sink { [weak self] locale in
                guard let self else { return }
                self.localizationService.setLocale(locale)
                guard self.isOnboardingCompleted else { return }
                Task { @MainActor in
                    await self.contentService.loadLocalizedContent(for: locale.identifier)
                }
            }
            .store(in: &cancellables)
        
        // Save profile changes. The value of now was read from the file a moment ago.
        $userProfile
            .dropFirst()
            .sink { [weak self] profile in
                guard let self else { return }
                self.storeProfile(profile)
                self.lifeAdmin.prepareDocuments(for: profile)
                self.configureCountryScope(profile)
                self.syncCountryContext(of: profile)
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .accountScopeDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.loadUserProfileForCurrentScope()
            }
            .store(in: &cancellables)

        // Job changes made without a network go out even if the job screens are not opened again.
        Task { MyJobsBook.shared.sendWaiting() }
    }
    
    func completeOnboarding() {
        isOnboardingCompleted = true
        UserDefaults.standard.set(true, forKey: "onboarding_completed")
        shouldPresentInitialAuthEntry = true
        UserDefaults.standard.set(true, forKey: "pending_initial_auth_entry")
        startInitialContentLoadIfNeeded()
        _ = roadmapSync
    }

    func restartOnboarding() {
        isOnboardingCompleted = false
        UserDefaults.standard.set(false, forKey: "onboarding_completed")
    }

    func markInitialAuthChoiceCompleted() {
        hasCompletedInitialAuthChoice = true
        UserDefaults.standard.set(true, forKey: "initial_auth_choice_completed")
        shouldPresentInitialAuthEntry = false
        UserDefaults.standard.set(false, forKey: "pending_initial_auth_entry")
    }
    
    func updateLocale(_ locale: Locale) {
        let normalized = AppLanguage(identifier: locale.identifier).locale
        guard currentLocale.identifier != normalized.identifier else { return }
        currentLocale = normalized
    }

    private func configureCountryScope(_ profile: UserProfile?) {
        let country = profile?.country ?? .switzerland
        let subdivision = profile?.administrativeAreaCode ?? country.defaultSubdivisionCode
        // The app language is the single source of truth; a profile synced from another device never overrides it.
        let language = currentLocale.identifier
        let previousCountry = APIClient.countryCode
        APIClient.configureCountry(country: country.rawValue, subdivision: subdivision, language: language)
        _contentService?.configureCountry(country.rawValue)

        // configureCountry clears the previous country's catalog, so reload it here;
        // before the initial load there is nothing to replace yet.
        guard previousCountry != APIClient.countryCode, hasStartedInitialContentLoad else { return }
        Task { @MainActor [weak self] in
            await self?.contentService.refreshContent()
        }
    }

    private func startInitialContentLoadIfNeeded() {
        guard !hasStartedInitialContentLoad else { return }
        hasStartedInitialContentLoad = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            // Let the first interactive frame commit before any local decoding.
            await Task.yield()
            await self.contentService.loadLocalizedContent(for: self.currentLocale.identifier)
        }
    }

    private static func encoded(_ profile: UserProfile) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys // the same profile always gives the same bytes
        return try? encoder.encode(profile)
    }

    private func storeProfile(_ profile: UserProfile?) {
        let key = AccountScopedStorage.userProfileKey
        guard let profile, let data = Self.encoded(profile) else {
            // Nothing was read for this account, so there is nothing of it to remove.
            guard storedProfile?.key == key else { return }
            storedProfile = nil
            ProtectedLocalStore.remove(key, legacyDefaultsKey: key)
            return
        }
        guard storedProfile?.key != key || storedProfile?.data != data else { return }
        do {
            try ProtectedLocalStore.write(data, for: key)
            storedProfile = (key, data)
        } catch {
            storedProfile = nil
        }
    }

    /// Tells the server the country and status when they differ from what it accepted last.
    private func syncCountryContext(of profile: UserProfile?) {
        guard let profile, KeychainStore.get("access_token")?.isEmpty == false else { return }
        let fields = [
            profile.country.rawValue, profile.administrativeAreaCode, profile.address?.city ?? "",
            profile.residenceStatusCode, profile.preferredLanguage, profile.currencyCode, profile.country.timeZoneIdentifier
        ]
        // A fingerprint is enough to compare; the residence status itself does not belong in the open settings file.
        let fingerprint = SHA256.hash(data: Data(fields.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
        let key = AccountScopedStorage.namespaced("country_context.accepted")
        countrySync?.cancel()
        guard UserDefaults.standard.string(forKey: key) != fingerprint else { return }
        // Whatever happens to this request, the server may no longer have the former value.
        UserDefaults.standard.removeObject(forKey: key)
        countrySync = Task {
            guard (try? await APIClient.syncCountryContext(profile)) != nil, !Task.isCancelled else { return }
            UserDefaults.standard.set(fingerprint, forKey: key)
        }
    }

    /// Called when the tokens of a new session are saved and before the profile is changed. What this phone already keeps
    /// for the account goes before what is still in memory from the guest.
    func openAccountProfile() {
        let key = AccountScopedStorage.userProfileKey
        guard ProtectedLocalStore.data(for: key, migratingFrom: key) != nil else { return }
        loadUserProfileForCurrentScope()
    }

    private func loadUserProfileForCurrentScope() {
        if let profileData = ProtectedLocalStore.data(
            for: AccountScopedStorage.userProfileKey,
            migratingFrom: AccountScopedStorage.userProfileKey
        ),
           let profile = try? JSONDecoder().decode(UserProfile.self, from: profileData) {
            storedProfile = Self.encoded(profile).map { (AccountScopedStorage.userProfileKey, $0) }
            userProfile = profile
        } else {
            storedProfile = nil
            userProfile = nil
        }
    }
}
