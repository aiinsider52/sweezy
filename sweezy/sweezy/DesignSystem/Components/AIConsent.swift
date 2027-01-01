import SwiftUI

/// The question before the first letter, CV or interview answer goes to OpenAI.
/// A yes is kept for the account. A no is not kept, so the next try asks again.
@MainActor
final class AIConsent: ObservableObject {
    @Published var isAsking = false

    private var waiting: (() -> Void)?
    private let defaults: UserDefaults
    private let key: () -> String

    nonisolated static var accountKey: String { AccountScopedStorage.namespaced("ai.openai_consent") }

    init(defaults: UserDefaults = .standard, key: @escaping () -> String = { AIConsent.accountKey }) {
        self.defaults = defaults
        self.key = key
    }

    var isGiven: Bool { defaults.bool(forKey: key()) }

    /// Runs `send` now if the person has already agreed, otherwise only after they tap Continue.
    func beforeSending(_ send: @escaping () -> Void) {
        guard !isGiven else { return send() }
        waiting = send
        isAsking = true
    }

    func accept() {
        defaults.set(true, forKey: key())
        let next = waiting
        waiting = nil
        next?()
    }

    func decline() { waiting = nil }
}

private struct AIConsentQuestion: ViewModifier {
    @ObservedObject var consent: AIConsent

    func body(content: Content) -> some View {
        content.alert("ai.consent.title".localized, isPresented: $consent.isAsking) {
            Button("common.cancel".localized, role: .cancel) { consent.decline() }
            Button("common.continue".localized) { consent.accept() }
        } message: {
            Text("ai.consent.text".localized)
        }
    }
}

extension View {
    func aiConsentQuestion(_ consent: AIConsent) -> some View {
        modifier(AIConsentQuestion(consent: consent))
    }
}
