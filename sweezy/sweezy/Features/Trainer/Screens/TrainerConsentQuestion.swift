import SwiftUI

/// The question before the first conversation. The one for letters and the CV says nothing about speaking, so this is its own.
private struct TrainerConsentQuestion: ViewModifier {
    @ObservedObject var consent: AIConsent

    func body(content: Content) -> some View {
        content.alert("trainer.consent.title".trainer, isPresented: $consent.isAsking) {
            Button("common.cancel".localized, role: .cancel) { consent.decline() }
            Button("common.continue".localized) { consent.accept() }
        } message: {
            Text("trainer.consent.text".trainer)
        }
    }
}

extension View {
    func trainerConsentQuestion(_ consent: AIConsent) -> some View { modifier(TrainerConsentQuestion(consent: consent)) }
}

extension AIConsent {
    static func forTrainer() -> AIConsent { AIConsent(key: { AccountScopedStorage.namespaced("trainer.openai_consent") }) }
}
