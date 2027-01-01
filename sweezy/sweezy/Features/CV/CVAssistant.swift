import SwiftUI

/// Everything that costs a free try or needs an account: better wording, the German version and the file.
@MainActor
final class CVAssistant: ObservableObject {
    enum Job: Equatable { case profile, experience, translation, file }
    /// The page and the sheet above it both can ask. Only the one in front shows the question.
    enum Host { case page, sheet }

    static let freeTries = 3

    @Published var host = Host.page
    @Published var asksToSignIn = false
    @Published var asksPrivacy = false
    @Published var showsGate = false
    @Published var showsPlus = false
    @Published private(set) var working: Job?
    @Published private(set) var problem: (job: Job, text: String)?
    @Published private(set) var used = 0

    private var identity = "guest"
    private var isSignedIn: () -> Bool = { false }
    private var waiting: (() -> Void)?
    private let subscription = SubscriptionManager.shared

    /// Nil with Plus: then nothing is counted.
    var left: Int? { subscription.isPremium ? nil : max(0, Self.freeTries - used) }

    private var usedKey: String { "cv_plus_free_actions_used_\(identity)" }
    /// The same answer as for letters and the interview, so people are asked once.
    private static var consentKey: String { AIConsent.accountKey }

    func prepare(email: String, isSignedIn: @escaping () -> Bool) async {
        identity = email.isEmpty ? "guest" : email.lowercased()
        self.isSignedIn = isSignedIn
        used = UserDefaults.standard.integer(forKey: usedKey)
        await subscription.load()
        objectWillChange.send()
        await count()
    }

    /// The server counts the tries with the assistant; files are counted here.
    private func count() async {
        guard isSignedIn(), let rights = await APIClient.fetchEntitlements(), !rights.is_premium else { return }
        note(used: max(used, Self.freeTries - rights.cv_free_uses_remaining))
    }

    private func note(used value: Int) {
        used = min(Self.freeTries, max(0, value))
        UserDefaults.standard.set(used, forKey: usedKey)
    }

    // MARK: Asking first

    private func mayGoOn() -> Bool {
        guard let left, left == 0 else { return true }
        showsGate = true
        APIClient.logPaywall(eventType: "view", context: SubscriptionSource.cv.rawValue)
        return false
    }

    /// Runs something that sends the text of the CV to the server.
    func run(_ job: Job, _ work: @escaping () async throws -> Void) {
        guard working == nil, mayGoOn() else { return }
        guard isSignedIn() else { asksToSignIn = true; return }
        guard UserDefaults.standard.bool(forKey: Self.consentKey) else {
            waiting = { [weak self] in self?.run(job, work) }
            asksPrivacy = true
            return
        }
        working = job
        problem = nil
        Task {
            do {
                try await work()
                if left != nil { note(used: used + 1) }
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch {
                problem = (job, explain(error))
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                await count()
            }
            working = nil
        }
    }

    /// Makes a file on the phone. Nothing is sent.
    func makeFile(_ work: () throws -> Void) {
        // It costs nothing, so it only counts as a try when there is something to buy.
        guard !Sales.isOpen || mayGoOn() else { return }
        problem = nil
        do {
            try work()
            if left != nil, Sales.isOpen { note(used: used + 1) }
        } catch {
            problem = (.file, "Не вдалося створити PDF. Перевірте, чи CV містить текст.".localized)
        }
    }

    func acceptPrivacy() {
        UserDefaults.standard.set(true, forKey: Self.consentKey)
        let next = waiting
        waiting = nil
        next?()
    }

    func declinePrivacy() { waiting = nil }

    func openPlus() {
        showsGate = false
        APIClient.logPaywall(eventType: "cta_click", context: SubscriptionSource.cv.rawValue)
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            showsPlus = true
        }
    }

    func problem(with job: Job) -> String? { problem?.job == job ? problem?.text : nil }

    private func explain(_ error: Error) -> String {
        let error = error as NSError
        if error.domain == NSURLErrorDomain { return "Немає з’єднання. Перевірте інтернет і повторіть.".localized }
        switch error.code {
        case 401: return "Сесія завершилась. Увійдіть знову.".localized
        case 402:
            note(used: Self.freeTries)
            showsGate = true
            return (Sales.isOpen ? "Безкоштовний ліміт використано. Відкрий Sweezy Plus для продовження." : "free_uses.none").localized
        case 409: return "CV змінився під час перекладу. Запустіть переклад ще раз.".localized
        case 422: return "Перевірте заповнені поля CV та спробуйте ще раз.".localized
        default: return "Сервіс AI тимчасово недоступний. Спробуйте пізніше.".localized
        }
    }
}

private struct CVAssistantQuestions: ViewModifier {
    @ObservedObject var assistant: CVAssistant
    let host: CVAssistant.Host

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: mine($assistant.asksToSignIn)) {
                AuthEntryView(showsCloseButton: true) { assistant.asksToSignIn = false }
            }
            .sheet(isPresented: mine($assistant.showsGate)) {
                Group {
                    if Sales.isOpen {
                        CVPlusGateSheet(freeActionsUsed: assistant.used, openPlus: assistant.openPlus) { assistant.showsGate = false }
                    } else {
                        FreeLimitView(source: .cv) { assistant.showsGate = false }
                    }
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
            }
            .fullScreenCover(isPresented: mine($assistant.showsPlus)) { SubscriptionView(source: .cv) }
            .alert("ai.consent.title".localized, isPresented: mine($assistant.asksPrivacy)) {
                Button("Скасувати".localized, role: .cancel) { assistant.declinePrivacy() }
                Button("Продовжити".localized) { assistant.acceptPrivacy() }
            } message: {
                Text("ai.consent.text".localized)
            }
    }

    private func mine(_ flag: Binding<Bool>) -> Binding<Bool> {
        Binding { flag.wrappedValue && assistant.host == host } set: { if assistant.host == host { flag.wrappedValue = $0 } }
    }
}

extension View {
    func cvAssistantQuestions(_ assistant: CVAssistant, on host: CVAssistant.Host) -> some View {
        modifier(CVAssistantQuestions(assistant: assistant, host: host))
    }
}

/// "Better wording", with the number of free tries next to it.
struct CVAssistantButton: View {
    let title: String
    let job: CVAssistant.Job
    @ObservedObject var assistant: CVAssistant
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: action) {
                HStack(spacing: 12) {
                    Group {
                        if assistant.working == job {
                            ProgressView().tint(JourneyVisual.lime)
                        } else {
                            Image(systemName: "sparkles").foregroundColor(JourneyVisual.lime)
                        }
                    }
                    .frame(width: 24)
                    Text(title).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    if let left = assistant.left {
                        Text(verbatim: "\(left)/\(CVAssistant.freeTries)")
                            .font(.system(size: 14, weight: .heavy))
                            .monospacedDigit()
                            .padding(.horizontal, 10)
                            .frame(minHeight: 28)
                            .background(PaperworkStyle.inkRaised, in: Capsule())
                            .accessibilityLabel("cv.free.left".localized(with: "\(left)"))
                    }
                }
                .font(.system(size: 16, weight: .heavy))
                .foregroundColor(.white)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(PaperworkStyle.ink, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
            .disabled(assistant.working != nil)
            if let problem = assistant.problem(with: job) { CVProblemText(text: problem) }
        }
    }
}

struct CVProblemText: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.circle.fill")
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(JourneyVisual.primaryText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(JourneyVisual.coral.opacity(0.18), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
