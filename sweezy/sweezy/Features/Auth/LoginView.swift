import SwiftUI

struct LoginView: View {
    var onRequestRegistration: (() -> Void)? = nil

    @EnvironmentObject private var appContainer: AppContainer
    @EnvironmentObject private var lockManager: AppLockManager
    @EnvironmentObject private var sessionManager: SessionManager
    @Environment(\.dismiss) private var dismiss

    @State private var email: String = ""
    @State private var password: String = ""
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?
    @State private var showReset: Bool = false
    @State private var showRegistration: Bool = false
    @State private var showEmailVerification: Bool = false
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case email, password
    }

    var body: some View {
        NavigationStack {
            AuthScaffold(
                scene: "login",
                eyebrow: "auth.login.eyebrow".localized,
                headline: "auth.login.headline.line1".localized,
                headlineMark: "auth.login.headline.line2".localized,
                subtitle: "auth.login.subtitle".localized,
                closeIdentifier: "auth.login.close",
                onClose: { dismiss() }
            ) {
                form
            }
        }
        .sheet(isPresented: $showReset) {
            PasswordResetSheet(initialEmail: normalizedEmail)
        }
        .sheet(isPresented: $showEmailVerification) {
            EmailVerificationSheet(initialEmail: email, initialName: appContainer.userProfile?.fullName.isEmpty == false ? appContainer.userProfile?.fullName : nil) {
                dismiss()
            }
            .environmentObject(appContainer)
            .environmentObject(lockManager)
            .environmentObject(sessionManager)
        }
        .sheet(isPresented: $showRegistration) {
            RegistrationView()
                .environmentObject(appContainer)
                .environmentObject(lockManager)
                .environmentObject(sessionManager)
        }
    }

    private var normalizedEmail: String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var canSubmit: Bool {
        !normalizedEmail.isEmpty && !password.isEmpty
    }

    // MARK: - Form

    private var form: some View {
        VStack(spacing: 14) {
            AuthField(
                label: "auth.login.email".localized,
                placeholder: "name@email.com",
                icon: "envelope.fill",
                text: $email,
                focus: $focusedField,
                field: .email,
                contentType: .emailAddress,
                keyboardType: .emailAddress,
                identifier: "auth.login.email"
            ) { focusedField = .password }

            AuthField(
                label: "auth.login.password".localized,
                placeholder: "••••••••",
                icon: "lock.fill",
                text: $password,
                focus: $focusedField,
                field: .password,
                isSecure: true,
                contentType: .password,
                submitLabel: .go,
                identifier: "auth.login.password"
            ) {
                focusedField = nil
                if canSubmit { Task { await login() } }
            }

            HStack {
                Spacer()
                Button { showReset = true } label: {
                    Text("auth.login.forgot_password".localized)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(JourneyVisual.primaryText)
                        .underline(color: JourneyVisual.lime)
                        .frame(minHeight: 32)
                }
                .buttonStyle(.plain)
            }
            .padding(.top, -4)

            if let errorMessage {
                AuthNotice(text: errorMessage)
            }

            AuthPrimaryButton(
                title: "auth.login.button".localized,
                isLoading: isLoading,
                isEnabled: canSubmit,
                identifier: "auth.login.submit"
            ) {
                focusedField = nil
                Task { await login() }
            }

            SocialAuthPanel(
                errorMessage: $errorMessage,
                onAuthenticated: { dismiss() }
            )
            .padding(.top, 4)

            AuthSwitchRow(
                prompt: "auth.login.no_account".localized,
                action: "auth.login.create".localized,
                identifier: "auth.login.openRegistration"
            ) {
                if let onRequestRegistration {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        onRequestRegistration()
                    }
                } else {
                    showRegistration = true
                }
            }

            // Guest mode (App Store 5.1.1): the app stays usable without an account.
            Button {
                sessionManager.continueAsGuest()
                dismiss()
            } label: {
                HStack(spacing: 6) {
                    Text("auth.login.continue_as_guest".localized)
                    Image(systemName: "arrow.right").font(.system(size: 12, weight: .bold))
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(JourneyVisual.secondaryText)
                .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("auth.login.guest")

            AuthSecurityNote(text: "auth.secure_connection".localized)
        }
        .animation(.easeOut(duration: 0.2), value: errorMessage)
    }

    private func login() async {
        errorMessage = nil
        isLoading = true
        do {
            let previousEmail = lockManager.userEmail
            let tokens = try await APIClient.login(email: normalizedEmail, password: password)
            try KeychainStore.save(tokens.access_token, for: "access_token")
            try KeychainStore.save(tokens.refresh_token, for: "refresh_token")
            try KeychainStore.save(tokens.user_id, for: "user_id")
            appContainer.openAccountProfile()
            #if DEBUG
            if !UserDefaults.standard.bool(forKey: "didSyncToBackend") {
                Task {
                    await AdminSyncService.syncAll(contentService: appContainer.contentService)
                    UserDefaults.standard.set(true, forKey: "didSyncToBackend")
                }
            }
            #endif
            withAnimation(Theme.Animation.smooth) {
                lockManager.userEmail = normalizedEmail
                lockManager.isRegistered = true
            }
            // Only the points: they are not kept per account. The statistics are, and a reset would empty those of this account.
            if previousEmail != normalizedEmail {
                appContainer.gamification.resetForNewUser()
            }
            // Prime user profile for Settings / Profile forms
            if var profile = appContainer.userProfile {
                profile.email = normalizedEmail
                appContainer.userProfile = profile
                sessionManager.activateAuthenticatedSession(
                    userID: tokens.user_id,
                    email: normalizedEmail,
                    name: profile.fullName.isEmpty ? nil : profile.fullName
                )
            } else {
                var profile = UserProfile()
                // Derive a readable name from email local-part if possible
                let local = normalizedEmail.split(separator: "@").first.map(String.init) ?? "User"
                profile.fullName = local.capitalized
                profile.email = normalizedEmail
                profile.preferredLanguage = appContainer.currentLocale.identifier
                appContainer.userProfile = profile
                sessionManager.activateAuthenticatedSession(
                    userID: tokens.user_id,
                    email: normalizedEmail,
                    name: profile.fullName
                )
            }
            dismiss()
        } catch let error {
            if APIClient.isEmailNotVerified(error) {
                errorMessage = nil
                showEmailVerification = true
            } else {
                errorMessage = AuthErrorPresenter.message(
                    for: error,
                    fallbackKey: "auth.error.generic"
                )
            }
        }
        isLoading = false
    }
}

// MARK: - Aurora Background Effect (shared for auth screens)
struct AuthAuroraBackground: View {
    @State private var animate = false
    
    var body: some View {
        ZStack {
            // Aurora blobs
            Circle()
                .fill(
                    RadialGradient(
                        colors: [Theme.Colors.primary.opacity(0.15), .clear],
                        center: .center,
                        startRadius: 0,
                        endRadius: 200
                    )
                )
                .frame(width: 400, height: 400)
                .offset(x: animate ? -50 : 50, y: animate ? -100 : -150)
                .blur(radius: 60)
            
            Circle()
                .fill(
                    RadialGradient(
                        colors: [Theme.Colors.primaryDark.opacity(0.12), .clear],
                        center: .center,
                        startRadius: 0,
                        endRadius: 180
                    )
                )
                .frame(width: 350, height: 350)
                .offset(x: animate ? 80 : 30, y: animate ? 150 : 100)
                .blur(radius: 50)
            
            Circle()
                .fill(
                    RadialGradient(
                        colors: [Theme.Colors.accent.opacity(0.1), .clear],
                        center: .center,
                        startRadius: 0,
                        endRadius: 150
                    )
                )
                .frame(width: 300, height: 300)
                .offset(x: animate ? -80 : -30, y: animate ? 80 : 120)
                .blur(radius: 40)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 8).repeatForever(autoreverses: true)) {
                animate = true
            }
        }
    }
}

// MARK: - Password reset sheet
/// Three steps on the same page: the email, the code from the email, the new password.
struct PasswordResetSheet: View {
    @Environment(\.dismiss) private var dismiss

    enum ResetStep: Int, CaseIterable {
        case email = 0
        case code = 1
        case newPassword = 2
        case success = 3

        var headline: (String, String) {
            switch self {
            case .email: return ("auth.reset.headline.email.line1".localized, "auth.reset.headline.email.line2".localized)
            case .code: return ("auth.reset.headline.code.line1".localized, "auth.reset.headline.code.line2".localized)
            case .newPassword: return ("auth.reset.headline.password.line1".localized, "auth.reset.headline.password.line2".localized)
            case .success: return ("auth.reset.headline.done.line1".localized, "auth.reset.headline.done.line2".localized)
            }
        }
    }

    private enum Field: Hashable {
        case email, newPassword, confirmPassword
    }

    @State private var currentStep: ResetStep = .email
    @State private var email: String
    @State private var code: String = ""
    @State private var newPassword: String = ""
    @State private var confirmPassword: String = ""
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?
    @State private var infoMessage: String?
    @FocusState private var focusedField: Field?
    @FocusState private var codeIsFocused: Bool

    init(initialEmail: String, initialToken: String? = nil) {
        _email = State(initialValue: initialEmail)
        if let token = initialToken, !token.isEmpty {
            let digits = String(token.filter(\.isNumber).prefix(6))
            if !digits.isEmpty {
                _code = State(initialValue: digits)
                _currentStep = State(initialValue: .code)
            }
        }
    }

    private var passwordStrength: PasswordStrength { PasswordStrength(password: newPassword) }
    private var passwordsMatch: Bool { newPassword == confirmPassword && !confirmPassword.isEmpty }
    private var canProceedToPassword: Bool { code.count == 6 && code.allSatisfy(\.isNumber) }
    private var canResetPassword: Bool { passwordStrength.isStrong && passwordsMatch }
    private var normalizedEmail: String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
    private var emailLooksValid: Bool {
        let value = normalizedEmail
        guard let at = value.firstIndex(of: "@") else { return false }
        return value[value.index(after: at)...].contains(".")
    }

    var body: some View {
        NavigationStack {
            ZStack {
                JourneyPageBackground()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        AuthTopBar(
                            eyebrow: stepKicker,
                            closeIdentifier: "auth.reset.close",
                            onClose: { dismiss() }
                        ) {
                            if currentStep == .code || currentStep == .newPassword {
                                Button {
                                    withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { goBack() }
                                } label: {
                                    Image(systemName: "chevron.left")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundColor(JourneyVisual.primaryText)
                                        .frame(width: 40, height: 40)
                                        .overlay(Circle().strokeBorder(JourneyVisual.softBorder, lineWidth: 1))
                                        .contentShape(Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("common.back".localized)
                            }
                        }

                        if currentStep != .success {
                            EditorialProgressBar(value: Double(currentStep.rawValue + 1) / 3)
                                .frame(height: 4)
                                .padding(.top, 12)
                                .animation(.spring(response: 0.45, dampingFraction: 0.85), value: currentStep)
                        }

                        Group {
                            switch currentStep {
                            case .email: emailStep
                            case .code: codeStep
                            case .newPassword: passwordStep
                            case .success: successStep
                            }
                        }
                        .transition(.asymmetric(
                            insertion: .move(edge: .trailing).combined(with: .opacity),
                            removal: .move(edge: .leading).combined(with: .opacity)
                        ))
                        .id(currentStep)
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
        .onChange(of: code) { _, _ in errorMessage = nil }
    }

    private var stepKicker: String {
        guard currentStep != .success else { return "auth.reset.step.done".localized }
        return String(format: "auth.reset.step_counter".localized, currentStep.rawValue + 1, 3)
    }

    private func headline(subtitle: String) -> some View {
        AuthHeadline(line: currentStep.headline.0, mark: currentStep.headline.1, subtitle: subtitle)
            .padding(.top, 20)
    }

    private var messages: some View {
        VStack(spacing: 10) {
            if let infoMessage {
                AuthNotice(text: infoMessage, icon: "checkmark.circle.fill", tint: JourneyVisual.accentStrong)
            }
            if let errorMessage {
                AuthNotice(text: errorMessage)
            }
        }
        .animation(.easeOut(duration: 0.2), value: errorMessage)
    }

    // MARK: Email

    private var emailStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            AuthSceneCard(scene: "password", height: 140)
                .padding(.top, 18)

            headline(subtitle: "auth.reset.subtitle".localized)

            VStack(spacing: 14) {
                AuthField(
                    label: "auth.login.email".localized,
                    placeholder: "name@email.com",
                    icon: "envelope.fill",
                    text: $email,
                    focus: $focusedField,
                    field: .email,
                    contentType: .emailAddress,
                    keyboardType: .emailAddress,
                    submitLabel: .send,
                    identifier: "auth.reset.email"
                ) {
                    if emailLooksValid { Task { await sendResetEmail() } }
                }

                messages

                AuthPrimaryButton(
                    title: "auth.reset.send_code".localized,
                    isLoading: isLoading,
                    isEnabled: emailLooksValid,
                    identifier: "auth.reset.send"
                ) {
                    focusedField = nil
                    Task { await sendResetEmail() }
                }
            }
            .padding(.top, 24)
        }
    }

    // MARK: Code

    private var codeStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            headline(subtitle: String(format: "auth.reset.code.subtitle_format".localized, normalizedEmail))

            AuthCodeField(
                code: $code,
                focus: $codeIsFocused,
                label: "auth.reset.step.code".localized,
                identifier: "auth.reset.code"
            )
            .padding(.top, 24)

            VStack(spacing: 14) {
                messages

                AuthPrimaryButton(
                    title: "common.next".localized,
                    isEnabled: canProceedToPassword,
                    identifier: "auth.reset.next"
                ) {
                    codeIsFocused = false
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) {
                        errorMessage = nil
                        infoMessage = nil
                        currentStep = .newPassword
                    }
                }

                AuthTextButton(
                    title: "auth.reset.resend_code".localized,
                    icon: "arrow.clockwise",
                    isEnabled: !isLoading,
                    identifier: "auth.reset.resend"
                ) {
                    Task { await sendResetEmail() }
                }
            }
            .padding(.top, 18)
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { codeIsFocused = true }
        }
    }

    // MARK: New password

    private var passwordStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            headline(subtitle: "auth.reset.new_password.subtitle".localized)

            VStack(spacing: 14) {
                AuthField(
                    label: "auth.reset.new_password.field".localized,
                    placeholder: "auth.registration.password_placeholder".localized,
                    icon: "lock.fill",
                    text: $newPassword,
                    focus: $focusedField,
                    field: .newPassword,
                    isSecure: true,
                    contentType: .newPassword,
                    identifier: "auth.reset.newPassword"
                ) { focusedField = .confirmPassword }

                AuthField(
                    label: "auth.reset.confirm_password.field".localized,
                    placeholder: "auth.reset.confirm_password.field".localized,
                    icon: "lock.rotation",
                    text: $confirmPassword,
                    focus: $focusedField,
                    field: .confirmPassword,
                    isSecure: true,
                    contentType: .newPassword,
                    submitLabel: .done,
                    identifier: "auth.reset.confirmPassword"
                ) {
                    focusedField = nil
                    if canResetPassword { Task { await resetPassword() } }
                }

                PasswordChecklist(password: newPassword)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if !confirmPassword.isEmpty && !passwordsMatch {
                    AuthNotice(text: "auth.reset.passwords_not_match".localized, icon: "xmark.circle.fill", tint: .orange)
                }

                messages

                AuthPrimaryButton(
                    title: "auth.reset.change_password".localized,
                    isLoading: isLoading,
                    isEnabled: canResetPassword,
                    identifier: "auth.reset.submit"
                ) {
                    focusedField = nil
                    Task { await resetPassword() }
                }
            }
            .padding(.top, 24)
            .animation(.easeOut(duration: 0.2), value: passwordsMatch)
        }
    }

    // MARK: Done

    private var successStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: "checkmark")
                .font(.system(size: 30, weight: .heavy))
                .foregroundStyle(.black)
                .frame(width: 72, height: 72)
                .background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .padding(.top, 28)

            headline(subtitle: "auth.reset.success.subtitle".localized)

            AuthPrimaryButton(
                title: "auth.reset.success.login".localized,
                identifier: "auth.reset.done"
            ) {
                dismiss()
            }
            .padding(.top, 28)
        }
        .onAppear { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    }

    // MARK: - Actions
    private func sendResetEmail() async {
        guard !isLoading else { return }
        errorMessage = nil
        infoMessage = nil
        isLoading = true

        do {
            email = normalizedEmail
            _ = try await APIClient.requestPasswordReset(email: normalizedEmail)
            await MainActor.run {
                isLoading = false
                code = ""
                infoMessage = "auth.reset.email_sent".localized
                withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) {
                    currentStep = .code
                }
            }
        } catch let error {
            await MainActor.run {
                isLoading = false
                errorMessage = AuthErrorPresenter.message(
                    for: error,
                    fallbackKey: "auth.error.generic"
                )
            }
        }
    }
    
    private func resetPassword() async {
        guard !isLoading else { return }
        errorMessage = nil
        infoMessage = nil
        isLoading = true

        do {
            email = normalizedEmail
            _ = try await APIClient.resetPassword(
                email: normalizedEmail,
                code: code,
                newPassword: newPassword
            )
            await MainActor.run {
                isLoading = false
                withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                    currentStep = .success
                }
            }
        } catch let error {
            await MainActor.run {
                isLoading = false
                errorMessage = AuthErrorPresenter.message(
                    for: error,
                    fallbackKey: "auth.error.generic"
                )
            }
        }
    }
    
    private func goBack() {
        switch currentStep {
        case .code:
            currentStep = .email
        case .newPassword:
            currentStep = .code
        default:
            break
        }
    }
}

// Password strength helpers are defined in PasswordStrength.swift (shared)
