import SwiftUI

/// The account, the file with a copy, and the two ways to delete. Everything happens on this page.
struct DataManagementView: View {
    @EnvironmentObject private var appContainer: AppContainer
    @EnvironmentObject private var lockManager: AppLockManager
    @EnvironmentObject private var sessionManager: SessionManager

    private enum Page: String, Identifiable {
        case registration, login
        var id: String { rawValue }
    }

    private struct Note: Equatable {
        let icon: String
        let text: String
        var isError = false
    }

    @State private var page: Page?
    @State private var erasing: DataErasure?
    @State private var isSigningOut = false
    @State private var isExporting = false
    @State private var isImporting = false
    @State private var document = SweezyBackupDocument(data: Data())
    @State private var note: Note?
    @State private var stored: [SettingsNumber] = []

    var body: some View {
        SettingsSheet(hills: false) {
            SettingsSheetTitle(text: "settings.data_management".localized)
            account
            onThisPhone
            copies
            danger
        }
        // Over the page, because the buttons that cause it are far down.
        .overlay(alignment: .bottom) {
            if let note { banner(note) }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: note)
        .task(id: note) {
            guard note != nil, (try? await Task.sleep(for: .seconds(5))) != nil else { return }
            note = nil
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: lockManager.isRegistered)
        .onAppear(perform: count)
        .onChange(of: lockManager.isRegistered) { count() }
        .sheet(item: $page) { page in
            switch page {
            case .registration: RegistrationView()
            case .login: LoginView()
            }
        }
        .sheet(item: $erasing) { erasure in
            DataErasureSheet(erasure: erasure) { finished(erasure) }
        }
        .sheet(isPresented: $isSigningOut) {
            SignOutSheet { finished(.phone) }
        }
        .fileExporter(isPresented: $isExporting, document: document, contentType: .json, defaultFilename: SweezyBackup.filename) { result in
            switch result {
            case .success: show("checkmark", "data.export.done")
            case .failure: show("exclamationmark", "data.export.failed", isError: true)
            }
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
            if case .success(let url) = result { restore(from: url) }
        }
    }

    // MARK: Account

    @ViewBuilder
    private var account: some View {
        if lockManager.isRegistered { signedIn } else { guest }
    }

    private var guest: some View {
        VStack(alignment: .leading, spacing: 18) {
            ZStack(alignment: .bottomTrailing) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("data.guest.title".localized)
                        .font(Editorial.display(26))
                        .tracking(-0.7)
                        .foregroundColor(.black)
                    Text("data.guest.text".localized)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(PaperworkStyle.limeSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 128)
                // Looks out from behind the buttons: the picture ends at the waist.
                PaperworkMascot(pose: .welcome, size: 136).offset(x: 4, y: 40).paperworkPops(after: 0.12)
            }
            HStack(spacing: 10) {
                Button { page = .registration } label: {
                    Text("settings.register".localized)
                        .foregroundColor(.white)
                        .padding(.horizontal, 20)
                        .frame(minWidth: 150, minHeight: 54)
                        .fixedSize(horizontal: true, vertical: false)
                        .background(Color.black, in: Capsule())
                }
                .layoutPriority(1)
                .accessibilityIdentifier("data.register")
                Button { page = .login } label: {
                    Text("auth.login.button".localized)
                        .foregroundColor(.black)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(JourneyVisual.lime, in: Capsule())
                        .overlay { Capsule().strokeBorder(Color.black, lineWidth: 2) }
                        .contentShape(Capsule())
                }
                .accessibilityIdentifier("data.login")
            }
            .font(.system(size: 16, weight: .heavy))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
        }
        .padding(20)
        .background(JourneyVisual.lime)
        .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
        .festiveSnow(cornerRadius: 32)
    }

    private var signedIn: some View {
        HStack(spacing: 14) {
            Text(verbatim: initials)
                .font(.system(size: 20, weight: .black))
                .foregroundColor(.black)
                .frame(width: 56, height: 56)
                .background(JourneyVisual.lime, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: lockManager.userName.isEmpty ? "settings.account".localized : lockManager.userName)
                    .font(.system(size: 19, weight: .heavy))
                    .foregroundColor(.white)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: lockManager.userEmail)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(PaperworkStyle.inkSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 4)
            Button { isSigningOut = true } label: {
                Text("settings.logout".localized)
                    .font(.system(size: 15, weight: .heavy))
                    .foregroundColor(.white)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(PaperworkStyle.inkRaised, in: Capsule())
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.95, hapticStyle: .light))
            .accessibilityIdentifier("data.logout")
        }
        .padding(18)
        .background(PaperworkStyle.ink)
        .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
        .festiveSnow(cornerRadius: 32)
    }

    private var initials: String {
        let letters = lockManager.userName.split(separator: " ").prefix(2).compactMap(\.first)
        return letters.isEmpty ? "S" : String(letters).uppercased()
    }

    // MARK: What is here

    private var onThisPhone: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsGroupTitle(text: "data.phone.title".localized)
            if stored.isEmpty {
                Text("data.phone.empty".localized)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                SettingsNumbers(items: stored)
            }
        }
    }

    private func count() {
        let saved = appContainer.savedItems
        stored = [
            SettingsNumber(title: "data.phone.cv".localized, value: CVDraft.isSaved(email: lockManager.userEmail) ? 1 : 0),
            SettingsNumber(title: "data.phone.letters".localized, value: LetterStore.shared.letters.count),
            SettingsNumber(title: "data.phone.appointments".localized, value: appContainer.appointmentRepository.appointments.count),
            SettingsNumber(title: "data.phone.deadlines".localized, value: appContainer.lifeAdmin.personalDeadlines.count),
            SettingsNumber(title: "data.phone.saved".localized, value: saved.eventIDs.count + saved.placeIDs.count + saved.listingIDs.count)
        ].filter { $0.value > 0 }
    }

    // MARK: Copy

    private var copies: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsGroupTitle(text: "data.copy.title".localized)
            HStack(spacing: 10) {
                copyTile("export", icon: "arrow.up", swatch: JourneyCategoryPalette.sky, action: export)
                copyTile("import", icon: "arrow.down", swatch: JourneyCategoryPalette.teal) { isImporting = true }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func copyTile(_ id: String, icon: String, swatch: JourneyCategorySwatch, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 14) {
                JourneyCategoryIcon(symbol: icon, swatch: swatch, size: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text("data.\(id).title".localized)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(JourneyVisual.primaryText)
                    Text("data.\(id).text".localized)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(JourneyVisual.secondaryText)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .settingsTile()
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.96, hapticStyle: .light))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("data.\(id)")
    }

    private func export() {
        do {
            document = SweezyBackupDocument(data: try SweezyBackup(of: appContainer).encoded())
            isExporting = true
        } catch {
            show("exclamationmark", "data.export.failed", isError: true)
        }
    }

    private func restore(from url: URL) {
        do {
            try SweezyBackup.read(from: url).restore(in: appContainer)
            count()
            show("checkmark", "data.import.done")
        } catch {
            AppLogger.error("Import failed: \(error)")
            show("exclamationmark", "data.import.failed", isError: true)
        }
    }

    // MARK: Delete

    private var danger: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsGroupTitle(text: "data.delete.title".localized)
            SettingsPanel {
                Button { erasing = .phone } label: {
                    SettingsActionRow(icon: "trash.fill", swatch: JourneyCategoryPalette.coral,
                                      title: "data.delete.phone.title".localized, note: "data.delete.phone.note".localized)
                }
                .accessibilityIdentifier("data.delete.phone")
                if lockManager.isRegistered {
                    SettingsPanelDivider()
                    Button { erasing = .account } label: {
                        SettingsActionRow(icon: "person.fill.xmark", swatch: JourneyCategoryPalette.coral,
                                          title: "settings.delete_account".localized, note: "data.delete.account.note".localized)
                    }
                    .accessibilityIdentifier("data.delete.account")
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func finished(_ erasure: DataErasure) {
        count()
        show("checkmark", "data.delete.\(erasure.rawValue).done")
    }

    // MARK: Result

    private func show(_ icon: String, _ key: String, isError: Bool = false) {
        note = Note(icon: icon, text: key.localized, isError: isError)
        UINotificationFeedbackGenerator().notificationOccurred(isError ? .error : .success)
        UIAccessibility.post(notification: .announcement, argument: key.localized)
    }

    private func banner(_ note: Note) -> some View {
        let swatch = note.isError ? JourneyCategoryPalette.coral : JourneyCategoryPalette.lime
        return HStack(spacing: 12) {
            JourneyCategoryIcon(symbol: note.icon, swatch: swatch, size: 38)
            Text(note.text)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(.white)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(PaperworkStyle.ink, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
        .padding(.horizontal, Editorial.pagePadding)
        .padding(.bottom, 12)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("data.note")
    }
}

/// What can be deleted: the traces on this phone, or the account together with them.
enum DataErasure: String, Identifiable {
    case phone, account
    var id: String { rawValue }

    var goes: [String] {
        self == .phone
            ? ["data.goes.documents", "data.goes.dates", "data.goes.plan"]
            : ["data.goes.account", "data.goes.chats", "data.goes.phone"]
    }

    var stays: [String] { self == .phone ? ["data.stays.account"] : ["data.stays.places"] + (Sales.isOpen ? ["data.stays.plus"] : []) }
}

/// Says what goes and what stays before anything is deleted.
private struct DataErasureSheet: View {
    let erasure: DataErasure
    let onDone: () -> Void
    @EnvironmentObject private var appContainer: AppContainer
    @EnvironmentObject private var lockManager: AppLockManager
    @EnvironmentObject private var sessionManager: SessionManager
    @Environment(\.dismiss) private var dismiss
    @State private var isBusy = false
    @State private var failure: String?
    @State private var height: CGFloat = 560

    var body: some View {
        SettingsSheet(isCalm: true, hills: false, isFitted: true) {
            VStack(alignment: .leading, spacing: 18) {
                SettingsSheetTitle(text: "data.delete.\(erasure.rawValue).question".localized)
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(erasure.goes, id: \.self) { DataSheetLine(icon: "xmark", swatch: JourneyCategoryPalette.coral, text: $0.localized) }
                    if erasure == .account || lockManager.isRegistered {
                        ForEach(erasure.stays, id: \.self) { DataSheetLine(icon: "checkmark", swatch: JourneyCategoryPalette.lime, text: $0.localized) }
                    }
                }
                if let failure {
                    Text(failure)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(JourneyCategoryPalette.coral.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(spacing: 6) {
                    Button(action: erase) {
                        ZStack {
                            if isBusy {
                                ProgressView().tint(.white)
                            } else {
                                Text("data.delete.confirm".localized)
                            }
                        }
                        .font(.system(size: 17, weight: .heavy))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, minHeight: 58)
                        .background(Color(red: 0.78, green: 0.16, blue: 0.12), in: Capsule())
                    }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .heavy))
                    .accessibilityIdentifier("data.delete.confirm")
                    Button { dismiss() } label: {
                        Text("common.cancel".localized)
                            .font(.system(size: 17, weight: .bold))
                            .foregroundColor(JourneyVisual.primaryText)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("data.delete.cancel")
                }
                .disabled(isBusy)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = SettingsSheetMetrics.height(of: $0) }
        }
        .presentationDetents([.height(height)])
        .presentationCornerRadius(36)
        .interactiveDismissDisabled(isBusy)
    }

    private func erase() {
        isBusy = true
        failure = nil
        Task {
            do {
                if erasure == .account { try await APIClient.deleteAccount() }
                appContainer.erasePersonalData { sessionManager.signOut() }
                dismiss()
                onDone()
            } catch {
                failure = error.localizedDescription
                isBusy = false
            }
        }
    }
}

private struct DataSheetLine: View {
    let icon: String
    let swatch: JourneyCategorySwatch
    let text: String

    var body: some View {
        HStack(spacing: 12) {
            JourneyCategoryIcon(symbol: icon, swatch: swatch, size: 34)
            Text(text)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(JourneyVisual.primaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Signing out keeps letters and the CV, because they are nowhere else. On a borrowed phone nobody would guess that.
private struct SignOutSheet: View {
    let onErased: () -> Void
    @EnvironmentObject private var appContainer: AppContainer
    @EnvironmentObject private var lockManager: AppLockManager
    @EnvironmentObject private var sessionManager: SessionManager
    @Environment(\.dismiss) private var dismiss
    @State private var height: CGFloat = 520

    var body: some View {
        SettingsSheet(isCalm: true, hills: false, isFitted: true) {
            VStack(alignment: .leading, spacing: 18) {
                SettingsSheetTitle(text: "data.signout.question".localized)
                VStack(alignment: .leading, spacing: 14) {
                    DataSheetLine(icon: "iphone", swatch: JourneyCategoryPalette.lime, text: "data.signout.stays".localized)
                    DataSheetLine(icon: "bubble.left.fill", swatch: JourneyCategoryPalette.sky, text: "data.signout.chats".localized)
                    DataSheetLine(icon: "trash.fill", swatch: JourneyCategoryPalette.coral, text: "data.signout.borrowed".localized)
                }
                VStack(spacing: 10) {
                    Button(action: leave) {
                        Text("settings.logout".localized)
                            .foregroundColor(.black)
                            .padding(.horizontal, 16)
                            .frame(maxWidth: .infinity, minHeight: 58)
                            .background(JourneyVisual.lime, in: Capsule())
                    }
                    .accessibilityIdentifier("data.signout.keep")
                    Button(action: leaveNothing) {
                        Text("data.signout.erase".localized)
                            .foregroundColor(.white)
                            .padding(.horizontal, 16)
                            .frame(maxWidth: .infinity, minHeight: 58)
                            .background(Color(red: 0.78, green: 0.16, blue: 0.12), in: Capsule())
                    }
                    .accessibilityIdentifier("data.signout.erase")
                    Button { dismiss() } label: {
                        Text("common.cancel".localized)
                            .foregroundColor(JourneyVisual.primaryText)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("data.signout.cancel")
                }
                .font(.system(size: 17, weight: .heavy))
                .multilineTextAlignment(.center)
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = SettingsSheetMetrics.height(of: $0) }
        }
        .presentationDetents([.height(height)])
        .presentationCornerRadius(36)
    }

    private func leave() {
        appContainer.chatStore.forgetCopy(of: KeychainStore.get("user_id") ?? "", keepingUnsent: true)
        sessionManager.signOut()
        dismiss()
    }

    private func leaveNothing() {
        appContainer.erasePersonalData(of: .current(email: lockManager.userEmail)) { sessionManager.signOut() }
        dismiss()
        onErased()
    }
}
