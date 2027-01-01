import AVFoundation
import Speech
import SwiftUI

/// The real microphone, voice and server, or the scripted ones of the UI tests.
@MainActor
enum TrainerDesk {
    static func listener() -> TrainerListening {
        #if DEBUG
        if let script = TrainerScript.requested { return script.listener() }
        #endif
        return SpeechAnalyzerListener()
    }

    static func speaker() -> TrainerSpeaking {
        #if DEBUG
        if let script = TrainerScript.requested { return script.speaker() }
        #endif
        return SystemTrainerSpeaker()
    }

    nonisolated static func server() -> TrainerServing {
        #if DEBUG
        if let script = TrainerScript.requested { return script.server() }
        #endif
        return TrainerAPI()
    }

    /// Whether "listen and repeat" makes sense now. A language that still has to be loaded needs internet.
    static func canListen(language: String, country: ResidenceCountry, isOnline: Bool) async -> Bool {
        #if DEBUG
        if let script = TrainerScript.requested { return script.canListen }
        #endif
        guard AVAudioApplication.shared.recordPermission != .denied,
              let engine = await SpeechEngine.make(locales: SpeechLocale.identifiers(language: language, country: country)) else { return false }
        switch await AssetInventory.status(forModules: [engine.module]) {
        case .installed: return true
        case .supported, .downloading: return isOnline
        default: return false
        }
    }
}

/// Everything that has to be right before a conversation opens: internet, account, server, conversations left, and the yes to OpenAI.
@MainActor
final class TrainerLauncher: ObservableObject {
    @Published var conversation: TrainerConversation?
    @Published var tasks: TrainerTaskSession?
    @Published var asksToSignIn = false
    @Published var showsPlus = false
    @Published private(set) var obstacle: TrainerObstacle?
    @Published private(set) var isChecking = false
    let consent = AIConsent.forTrainer()

    private let store = TrainerStore.shared
    private let quotaStore = TrainerQuotaStore.shared
    /// What the person wanted before the sign-in sheet came up.
    private var waiting: SavedConversation?

    /// Kept up to date by `trainerLauncher(_:)`.
    @Published fileprivate(set) var isSignedIn = false
    fileprivate(set) var isOnline = true
    fileprivate(set) var track: (String, [String: String]) -> Void = { _, _ in }

    static var country: ResidenceCountry { ResidenceCountry(rawValue: APIClient.countryCode) ?? .switzerland }

    func start(_ topic: TrainerTopic) { begin(SavedConversation(topic: topic, startedAt: Date())) }

    /// Goes on with a conversation that was not finished. It has been counted already.
    func resume(_ saved: SavedConversation) { begin(saved) }

    /// The sheet for signing in is gone. Whoever has signed in gets the conversation, one cover after the other.
    fileprivate func signInClosed() {
        let saved = waiting
        waiting = nil
        if let saved, isSignedIn { begin(saved) }
    }

    /// Asks the server how many conversations are left. That also wakes it while the person is still reading.
    func prepare() async {
        guard isOnline else { return }
        if isSignedIn { await quotaStore.refresh() } else { await quotaStore.lookAsGuest() }
    }

    private func begin(_ saved: SavedConversation) {
        obstacle = nil
        guard isOnline else { return show(.offline) }
        guard quotaStore.availability != .closed else { return show(.notYet) }
        guard isSignedIn else {
            waiting = saved
            asksToSignIn = true
            return
        }
        guard !isChecking else { return }
        Task {
            // Nobody should speak a whole answer and only then hear that there is nobody to talk to.
            if quotaStore.availability == .unknown {
                isChecking = true
                let asking = Task { await quotaStore.refresh() }
                _ = await asking.isDone(within: 5)
                isChecking = false
            }
            guard quotaStore.availability != .closed else { return show(.notYet) }
            if saved.answers.isEmpty, let quota = quotaStore.quota, quota.left <= 0 {
                return show(quota.isPlus ? .dayUsedUp : .weekUsedUp(plusDaily: quota.plusDaily))
            }
            consent.beforeSending { [self] in open(saved) }
        }
    }

    private func show(_ obstacle: TrainerObstacle) {
        withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) { self.obstacle = obstacle }
        UIAccessibility.post(notification: .layoutChanged, argument: nil)
    }

    func clearObstacle() { obstacle = nil }

    private func open(_ saved: SavedConversation) {
        conversation = TrainerConversation(
            saved, listener: TrainerDesk.listener(), speaker: TrainerDesk.speaker(), server: TrainerDesk.server(), store: store, quotaStore: quotaStore,
            country: Self.country, beats: .standard(isFirstInScene: !store.progress.finished.keys.contains { $0.hasPrefix(saved.topic.scene.rawValue + ".") }),
            sendsOnlyOnTap: { UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning || UIAccessibility.isReduceMotionEnabled },
            isVoiceOverOn: { UIAccessibility.isVoiceOverRunning }, track: track
        )
    }

    func openTasks(scene: TrainerScene, level: TrainerLevel, wordsOnly: Bool = false) {
        Task {
            let canListen = await TrainerDesk.canListen(language: "de", country: Self.country, isOnline: isOnline)
            tasks = .round(scene: scene, level: level, wordsOnly: wordsOnly, canListen: canListen, store: store)
        }
    }
}

extension TrainerConversation: Identifiable {
    nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }
}

/// Shows whatever a launcher opens, on top of any page of the trainer, and tells it about the account and the internet.
private struct TrainerLauncherHost: ViewModifier {
    @ObservedObject var launcher: TrainerLauncher
    @ObservedObject private var network = GlobalNetworkMonitor.shared
    @EnvironmentObject private var appContainer: AppContainer
    @EnvironmentObject private var lockManager: AppLockManager
    @EnvironmentObject private var sessionManager: SessionManager

    private var isSignedIn: Bool {
        #if DEBUG
        if let script = TrainerScript.requested { return script.isSignedIn }
        #endif
        return sessionManager.isAuthenticated
    }

    private var isOnline: Bool {
        #if DEBUG
        if let script = TrainerScript.requested { return script.isOnline }
        #endif
        return network.isOnline
    }

    func body(content: Content) -> some View {
        content
            .trainerConsentQuestion(launcher.consent)
            .sheet(isPresented: $launcher.asksToSignIn, onDismiss: launcher.signInClosed) {
                AuthEntryView(showsCloseButton: true) { launcher.asksToSignIn = false }
                    .environmentObject(appContainer)
                    .environmentObject(lockManager)
                    .environmentObject(sessionManager)
            }
            .onChange(of: isSignedIn, initial: true) { _, isSignedIn in
                launcher.isSignedIn = isSignedIn
                if isSignedIn { launcher.asksToSignIn = false }
            }
            .onChange(of: isOnline, initial: true) { _, isOnline in
                launcher.isOnline = isOnline
                if isOnline, launcher.obstacle == .offline { launcher.clearObstacle() }
            }
            .onAppear {
                let telemetry = appContainer.telemetry
                launcher.track = { telemetry.info($0, source: "trainer", meta: $1) }
            }
            .task(id: isSignedIn) { await launcher.prepare() }
            .fullScreenCover(item: $launcher.conversation) { TrainerConversationView(conversation: $0) }
            // Each cover hangs on a view of its own: two on one view would hide each other.
            .background { Color.clear.fullScreenCover(item: $launcher.tasks) { TrainerTasksView(session: $0, track: launcher.track) } }
            .background { Color.clear.fullScreenCover(isPresented: $launcher.showsPlus) { SubscriptionView(source: .trainer) } }
    }
}

extension View {
    func trainerLauncher(_ launcher: TrainerLauncher) -> some View { modifier(TrainerLauncherHost(launcher: launcher)) }
}
