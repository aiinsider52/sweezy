import Combine
import SwiftUI

struct EmailVerificationSheet: View {
    @EnvironmentObject private var appContainer: AppContainer
    @EnvironmentObject private var lockManager: AppLockManager
    @EnvironmentObject private var sessionManager: SessionManager
    @Environment(\.dismiss) private var dismiss

    private let email: String
    private let initialName: String?
    private let onVerified: (() -> Void)?

    @State private var code = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var infoMessage: String?
    @State private var verificationComplete = false
    @State private var resendAvailableAt = Date().addingTimeInterval(60)
    @State private var resendSecondsRemaining = 60
    @FocusState private var codeIsFocused: Bool

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    init(initialEmail: String, initialName: String? = nil, onVerified: (() -> Void)? = nil) {
        self.email = initialEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.initialName = initialName
        self.onVerified = onVerified
    }

    private var sanitizedCode: String {
        String(code.filter(\.isNumber).prefix(6))
    }

    private var canSubmit: Bool {
        sanitizedCode.count == 6 && !isLoading
    }

    var body: some View {
        NavigationStack {
            ZStack {
                JourneyVisual.pageBackground.ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        AuthTopBar(
                            eyebrow: "auth.verify.step_label".localized,
                            closeIdentifier: "auth.verify.close",
                            closeDisabled: isLoading,
                            onClose: dismiss.callAsFunction
                        )

                        if verificationComplete {
                            successContent
                        } else {
                            verificationContent
                        }
                    }
                    .padding(.horizontal, Editorial.pagePadding)
                    .padding(.top, 10)
                    .padding(.bottom, 40)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .interactiveDismissDisabled(isLoading)
        .onAppear {
            refreshResendCountdown()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                codeIsFocused = true
            }
        }
        .onReceive(timer) { _ in
            refreshResendCountdown()
        }
        .onChange(of: code) { _, _ in
            if errorMessage != nil {
                errorMessage = nil
            }
        }
    }

    private var verificationContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            AuthHeadline(
                line: "auth.verify.headline.line1".localized,
                mark: "auth.verify.headline.line2".localized,
                subtitle: "auth.verify.editorial_subtitle".localized
            )
            .padding(.top, 18)

            sentToRow
                .padding(.top, 22)

            AuthCodeField(
                code: $code,
                focus: $codeIsFocused,
                label: "auth.verify.code_label".localized,
                identifier: "auth.verify.code"
            )
            .padding(.top, 22)

            VStack(spacing: 14) {
                if let infoMessage {
                    AuthNotice(text: infoMessage, icon: "checkmark.circle.fill", tint: JourneyVisual.accentStrong)
                }
                if let errorMessage {
                    AuthNotice(text: errorMessage)
                }

                AuthPrimaryButton(
                    title: "auth.verify.confirm".localized,
                    isLoading: isLoading,
                    isEnabled: canSubmit || isLoading,
                    identifier: "auth.verify.submit"
                ) {
                    codeIsFocused = false
                    Task { await verifyEmail() }
                }

                AuthTextButton(
                    title: resendButtonTitle,
                    icon: "arrow.clockwise",
                    isEnabled: !isLoading && resendSecondsRemaining == 0,
                    identifier: "auth.verify.resend"
                ) {
                    Task { await resendCode() }
                }
            }
            .padding(.top, 18)
            .animation(.easeOut(duration: 0.2), value: errorMessage)
            .animation(.easeOut(duration: 0.2), value: infoMessage)

            Rectangle()
                .fill(JourneyVisual.hairline)
                .frame(height: 1)
                .padding(.top, 10)

            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "envelope.open")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(JourneyVisual.primaryText)
                Text("auth.verify.resend_warning".localized)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 14)
        }
    }

    /// Where the code went: hairline row with the address in bold.
    private var sentToRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "envelope.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.black)
                .frame(width: 36, height: 36)
                .background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text("auth.verify.sent_to".localized)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(JourneyVisual.secondaryText)
                Text(email)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(JourneyVisual.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
        .overlay(alignment: .top) { Rectangle().fill(JourneyVisual.hairline).frame(height: 1) }
        .overlay(alignment: .bottom) { Rectangle().fill(JourneyVisual.hairline).frame(height: 1) }
    }

    private var successContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: "checkmark")
                .font(.system(size: 30, weight: .heavy))
                .foregroundStyle(.black)
                .frame(width: 72, height: 72)
                .background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .padding(.top, 28)

            AuthHeadline(
                line: "auth.verify.success.headline.line1".localized,
                mark: "auth.verify.success.headline.line2".localized,
                subtitle: "auth.verify.success.body".localized
            )
            .padding(.top, 22)

            AuthPrimaryButton(
                title: "auth.verify.success.continue".localized,
                identifier: "auth.verify.continue"
            ) {
                dismiss()
                onVerified?()
            }
            .padding(.top, 28)
        }
    }

    private var resendButtonTitle: String {
        guard resendSecondsRemaining > 0 else {
            return "auth.verify.resend".localized
        }
        return String(format: "auth.verify.resend_countdown".localized, resendSecondsRemaining)
    }

    private func refreshResendCountdown() {
        resendSecondsRemaining = max(0, Int(ceil(resendAvailableAt.timeIntervalSinceNow)))
    }

    private func resetResendCountdown() {
        resendAvailableAt = Date().addingTimeInterval(60)
        refreshResendCountdown()
    }

    private func verifyEmail() async {
        guard canSubmit else { return }
        errorMessage = nil
        infoMessage = nil
        isLoading = true

        do {
            let tokens = try await APIClient.confirmEmailVerification(email: email, code: sanitizedCode)
            try await MainActor.run {
                try AuthSessionBootstrapper.finishAuthenticatedSession(
                    email: email,
                    name: resolvedDisplayName,
                    tokens: tokens,
                    appContainer: appContainer,
                    lockManager: lockManager,
                    sessionManager: sessionManager
                )
                isLoading = false
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                withAnimation(.spring(response: 0.4, dampingFraction: 0.84)) {
                    verificationComplete = true
                }
            }
        } catch {
            await MainActor.run {
                isLoading = false
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                errorMessage = AuthErrorPresenter.message(
                    for: error,
                    fallbackKey: "auth.verify.error.invalid_or_expired"
                )
                codeIsFocused = true
            }
        }
    }

    private func resendCode() async {
        guard !isLoading, resendSecondsRemaining == 0 else { return }
        errorMessage = nil
        infoMessage = nil
        isLoading = true

        do {
            _ = try await APIClient.requestEmailVerification(email: email)
            await MainActor.run {
                isLoading = false
                code = ""
                infoMessage = "auth.verify.resent".localized
                resetResendCountdown()
                codeIsFocused = true
            }
        } catch {
            await MainActor.run {
                isLoading = false
                errorMessage = AuthErrorPresenter.message(
                    for: error,
                    fallbackKey: "auth.verify.error.resend_failed"
                )
            }
        }
    }

    private var resolvedDisplayName: String? {
        let trimmedInitialName = initialName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedInitialName.isEmpty { return trimmedInitialName }

        let storedName = lockManager.userName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !storedName.isEmpty { return storedName }

        let localPart = email.split(separator: "@").first.map(String.init) ?? ""
        return localPart.isEmpty ? nil : localPart.capitalized
    }
}
