import SwiftUI
import UserNotifications

/// What Sweezy will say next, what it may talk about, and when it keeps still.
struct NotificationSettingsView: View {
    @EnvironmentObject private var appContainer: AppContainer
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    @State private var isOn = NotificationPreference.isEnabled
    @State private var isBlocked = false
    @State private var isLoaded = false
    @State private var isWorking = false
    /// Sent to the phone's settings by the switch, so coming back with permission switches it on.
    @State private var waitsForPermission = false
    @State private var reminders: [UpcomingReminder] = []
    @State private var showsAll = false
    @State private var planReminders = PlanReminderPreference.isEnabled
    @State private var deadlineReminders = DeadlineReminderPreference.isEnabled
    @State private var engagement = EngagementPreferences.default

    private static let shortList = 4
    private var isSignedIn: Bool { NotificationsAPI.isSignedIn }
    private var hasPlan: Bool { appContainer.firstWeekService.tasks.contains { !$0.isDone } }

    var body: some View {
        SettingsSheet(hills: false) {
            SettingsSheetTitle(text: "settings.notifications".localized)
            NotificationLockScreen(
                state: isBlocked ? .blocked : !isOn ? .off : reminders.first.map { .next($0) } ?? .empty,
                waiting: max(0, reminders.count - 1),
                isReady: isLoaded && !(isOn && isWorking && reminders.isEmpty),
                isOn: Binding(get: { isOn }, set: { switchTo($0) }),
                openPhoneSettings: openPhoneSettings,
                addDate: { open(.deadlines) }
            )
            if isOn, reminders.count > 1 { planned }
            topics
            NotificationNightCard(mentionsNews: isOn && isSignedIn && (engagement.eventsEnabled || engagement.marketplaceEnabled))
            Label("notify.privacy".localized, systemImage: "lock.fill")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(JourneyVisual.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.86), value: isOn)
        .animation(.spring(response: 0.45, dampingFraction: 0.86), value: reminders)
        .task { await refresh() }
        .task {
            guard isSignedIn, let loaded = try? await NotificationsAPI.preferences() else { return }
            engagement = loaded
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refresh() } }
        }
    }

    // MARK: What comes after the next one

    private var planned: some View {
        let later = Array(reminders.dropFirst())
        let shown = showsAll ? later : Array(later.prefix(Self.shortList))
        return VStack(alignment: .leading, spacing: 14) {
            SettingsGroupTitle(text: "notify.later".localized)
            SettingsPanel {
                ForEach(Array(shown.enumerated()), id: \.element.id) { order, reminder in
                    if order > 0 { SettingsPanelDivider() }
                    row(reminder)
                }
                if later.count > shown.count {
                    SettingsPanelDivider()
                    Button {
                        withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { showsAll = true }
                    } label: {
                        HStack(spacing: 8) {
                            Text("notify.show_all".localized(with: "\(later.count)"))
                            Image(systemName: "chevron.down").font(.system(size: 13, weight: .bold))
                        }
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(JourneyVisual.primaryText)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("notify.show_all")
                }
            }
        }
    }

    /// "Your plan for today" and "expires tomorrow" are right on that morning, not in a list that is read weeks before.
    private func row(_ reminder: UpcomingReminder) -> some View {
        var title = reminder.title, note = reminder.body
        if reminder.kind == .plan {
            title = "notify.topic.plan".localized
        } else if let (item, days) = expiry(of: reminder) {
            title = item.title
            note = days == 1 ? "notify.before.day".localized : "notify.before.days".localized(with: "\(days)")
        }
        return NotificationDateRow(reminder: reminder, title: title, note: note)
    }

    /// "life.expiry.<document>.<days before>"
    private func expiry(of reminder: UpcomingReminder) -> (ExpiryItem, Int)? {
        guard reminder.kind == .document, let dot = reminder.id.lastIndex(of: "."),
              let days = Int(reminder.id[reminder.id.index(after: dot)...]) else { return nil }
        let id = reminder.id[..<dot].dropFirst(LifeAdminService.reminderPrefix.count)
        return appContainer.lifeAdmin.expiryItems.first { $0.id == id }.map { ($0, days) }
    }

    // MARK: Topics

    /// One switch per kind, so people mute what bores them instead of everything. While all is off
    /// the same list says what they would get.
    private var topics: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsGroupTitle(text: (isOn ? "notify.topics" : "notify.topics.off").localized)
            SettingsPanel {
                if hasPlan {
                    topic("plan", icon: "checklist", swatch: JourneyCategoryPalette.lime,
                          title: "notify.topic.plan", note: "notify.topic.plan_hint", isOn: $planReminders)
                    SettingsPanelDivider()
                }
                topic("deadlines", icon: "calendar.badge.clock", swatch: JourneyCategoryPalette.coral,
                      title: "settings.notifications.topic.deadlines", note: "settings.notifications.topic.deadlines_hint", isOn: $deadlineReminders)
                if isSignedIn {
                    SettingsPanelDivider()
                    topic("events", icon: "party.popper.fill", swatch: JourneyCategoryPalette.lilac,
                          title: "settings.notifications.topic.events", note: "settings.notifications.topic.events_hint",
                          isOn: serverSwitch(\.eventsEnabled) { try await NotificationsAPI.updatePreferences(events: $0) })
                    SettingsPanelDivider()
                    topic("marketplace", icon: "bag.fill", swatch: JourneyCategoryPalette.sand,
                          title: "settings.notifications.topic.marketplace", note: "settings.notifications.topic.marketplace_hint",
                          isOn: serverSwitch(\.marketplaceEnabled) { try await NotificationsAPI.updatePreferences(marketplace: $0) })
                }
                // These two have no switch of their own: somebody waits for an answer, or the user chose the time.
                if !isOn {
                    SettingsPanelDivider()
                    NotificationTopicRow(icon: "person.2.wave.2.fill", swatch: JourneyCategoryPalette.teal,
                                         title: "notify.topic.appointments".localized, note: "notify.topic.appointments_hint".localized)
                    SettingsPanelDivider()
                    NotificationTopicRow(icon: "bubble.left.and.bubble.right.fill", swatch: JourneyCategoryPalette.sky,
                                         title: "notify.topic.messages".localized, note: "notify.topic.messages_hint".localized)
                }
            }
        }
        .onChange(of: planReminders) { _, value in
            PlanReminderPreference.isEnabled = value
            Task {
                _ = await appContainer.firstWeekService.scheduleReminders(using: appContainer.notificationService)
                await loadReminders()
            }
        }
        .onChange(of: deadlineReminders) { _, value in
            DeadlineReminderPreference.isEnabled = value
            Task {
                await appContainer.lifeAdmin.syncExpiryReminders()
                await loadReminders()
            }
        }
    }

    private func topic(_ id: String, icon: String, swatch: JourneyCategorySwatch, title: String, note: String, isOn: Binding<Bool>) -> some View {
        NotificationTopicRow(icon: icon, swatch: swatch, title: title.localized, note: note.localized, isOn: self.isOn ? isOn : nil, id: id)
    }

    /// Flips the switch at once and rolls it back if the server refuses.
    private func serverSwitch(
        _ keyPath: WritableKeyPath<EngagementPreferences, Bool>,
        save: @escaping (Bool) async throws -> EngagementPreferences
    ) -> Binding<Bool> {
        Binding(
            get: { engagement[keyPath: keyPath] },
            set: { value in
                let previous = engagement
                engagement[keyPath: keyPath] = value
                Task { @MainActor in
                    do { engagement = try await save(value) } catch { engagement = previous }
                }
            }
        )
    }

    // MARK: State

    @MainActor
    private func refresh() async {
        let service = appContainer.notificationService
        await service.refreshAuthorizationStatus()
        isBlocked = service.authorizationStatus == .denied
        if waitsForPermission, service.isAuthorized {
            waitsForPermission = false
            switchTo(true)
            return
        }
        // While the switch is being carried out, what it shows is what the user wants.
        guard !isWorking else { return }
        if UserDefaults.standard.object(forKey: NotificationPreference.enabledKey) == nil, service.isAuthorized {
            NotificationPreference.isEnabled = true
        }
        isOn = NotificationPreference.isEnabled && service.isAuthorized
        await loadReminders()
        isLoaded = true
    }

    @MainActor
    private func loadReminders() async {
        reminders = UpcomingReminder.list(await appContainer.notificationService.getPendingNotifications())
    }

    /// The switch moves at once and the work follows. A tap during the work is carried out right after it.
    @MainActor
    private func switchTo(_ value: Bool) {
        isOn = value
        guard !isWorking else { return }
        isWorking = true
        Task {
            var done: Bool?
            while done != isOn {
                let wanted = isOn
                let result = wanted ? await turnOn() : await turnOff()
                if result != wanted { isOn = result }
                done = result
            }
            isWorking = false
            await refresh()
        }
    }

    /// Returns whether reminders are on now.
    @MainActor
    private func turnOn() async -> Bool {
        let service = appContainer.notificationService
        await service.refreshAuthorizationStatus()
        if service.authorizationStatus == .denied {
            isBlocked = true
            openPhoneSettings()
            return false
        }
        var granted = service.isAuthorized
        if !granted { granted = await service.requestPermission() }
        NotificationPreference.isEnabled = granted
        guard granted else { return false }
        await bringRemindersBack()
        await loadReminders()
        // Talks to the server; the page does not have to wait for it.
        Task { await SweezyAppDelegate.registerForChatPush() }
        return true
    }

    @MainActor
    private func turnOff() async -> Bool {
        let service = appContainer.notificationService
        PausedReminders.save(await service.getPendingNotifications())
        NotificationPreference.isEnabled = false
        service.cancelAllNotifications()
        Task { await SweezyAppDelegate.disableChatPush() }
        return false
    }

    @MainActor
    private func bringRemindersBack() async {
        for request in PausedReminders.take() { try? await UNUserNotificationCenter.current().add(request) }
        appContainer.appointmentRepository.restoreReminders()
        _ = await appContainer.firstWeekService.scheduleReminders(using: appContainer.notificationService)
        await appContainer.lifeAdmin.syncExpiryReminders()
    }

    private func openPhoneSettings() {
        waitsForPermission = true
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
    }

    /// The deadlines open over the tabs, so this page has to be gone first.
    private func open(_ link: DeepLink) {
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(550))
            DeepLinkService.shared.navigate(to: link)
        }
    }
}

// MARK: - Lock screen

/// A small lock screen that shows the next reminder the way it will arrive.
private struct NotificationLockScreen: View {
    enum Phase: Equatable { case next(UpcomingReminder), empty, off, blocked }

    let state: Phase
    let waiting: Int
    let isReady: Bool
    @Binding var isOn: Bool
    let openPhoneSettings: () -> Void
    let addDate: () -> Void

    private var isAsleep: Bool { state == .off || state == .blocked }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch state {
                case .next(let reminder): next(reminder)
                case .empty: message("notify.empty.title", "notify.empty.text", button: "notify.empty.button", action: addDate)
                case .off: message("notify.off.title", "notify.off.text")
                case .blocked: message("notify.blocked.title", "notify.blocked.text", button: "notify.blocked.button", action: openPhoneSettings)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(isReady ? 1 : 0)
            switchBar
        }
        .padding(12)
        .frame(minHeight: 400)
        .background { wallpaper }
        .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
        .festiveSnow(cornerRadius: 34)
        .animation(.easeInOut(duration: 0.35), value: isAsleep)
    }

    private var wallpaper: some View {
        GeometryReader { area in
            FestiveImage(name: CityArtwork.name("directory"))
                .scaledToFill()
                // The city stands on the left of the picture, the people on the right.
                .frame(width: area.size.width, height: area.size.height, alignment: .topLeading)
                .cropped()
                .grayscale(isAsleep ? 1 : 0)
                .overlay {
                    LinearGradient(stops: [.init(color: .black.opacity(isAsleep ? 0.72 : 0.5), location: 0),
                                           .init(color: .black.opacity(isAsleep ? 0.66 : state == .empty ? 0.55 : 0.16), location: 0.5),
                                           .init(color: .black.opacity(isAsleep ? 0.8 : 0.6), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
        }
        .accessibilityHidden(true)
    }

    // MARK: The next reminder

    private func next(_ reminder: UpcomingReminder) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                Text(ReminderDate.day(reminder.date))
                    .font(.system(size: 18, weight: .bold))
                Text(ReminderDate.time(reminder.date))
                    .font(.system(size: 84, weight: .heavy))
                    .tracking(-3)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .foregroundColor(.white)
            .shadow(color: .black.opacity(0.25), radius: 10, y: 2)
            Spacer(minLength: 18)
            banner(reminder)
                .background(alignment: .bottom) { plates }
                .padding(.bottom, waiting == 0 ? 12 : waiting == 1 ? 20 : 28)
                .paperworkRises(after: 0.15)
        }
        .padding(.top, 20)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([ReminderDate.day(reminder.date), ReminderDate.time(reminder.date), reminder.title, reminder.body]
            .filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityIdentifier("notify.next")
    }

    private func banner(_ reminder: UpcomingReminder) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(AppIconOption.current.previewAsset)
                .resizable()
                .scaledToFill()
                .frame(width: 42, height: 42)
                .cropped(to: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(reminder.title).font(.system(size: 16, weight: .bold)).foregroundColor(.black)
                if !reminder.body.isEmpty {
                    Text(reminder.body).font(.system(size: 15, weight: .medium)).foregroundColor(.black.opacity(0.72)).lineLimit(4)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    /// The edges of the ones that wait behind it.
    private var plates: some View {
        ZStack(alignment: .bottom) {
            ForEach([2, 1].filter { $0 <= waiting }, id: \.self) { depth in
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Color.white.opacity(depth == 1 ? 0.62 : 0.36))
                    .frame(height: 60)
                    .padding(.horizontal, CGFloat(depth) * 14)
                    .offset(y: CGFloat(depth) * 8)
            }
        }
    }

    // MARK: Nothing to show

    private func message(_ title: String, _ text: String, button: String? = nil, action: @escaping () -> Void = {}) -> some View {
        VStack(spacing: 10) {
            Image(systemName: isAsleep ? "bell.slash.fill" : "bell.fill")
                .font(.system(size: 30, weight: .bold))
                .foregroundColor(.black)
                .frame(width: 72, height: 72)
                .background(isAsleep ? Color.white : JourneyVisual.lime, in: Circle())
                .paperworkPops(after: 0.1)
                .padding(.bottom, 6)
                .accessibilityHidden(true)
            Text(title.localized)
                .font(Editorial.display(30))
                .tracking(-0.8)
            Text(text.localized)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(.white.opacity(0.88))
            if let button {
                Button(action: action) {
                    Text(button.localized)
                        .font(.system(size: 17, weight: .heavy))
                        .foregroundColor(.black)
                        .padding(.horizontal, 26)
                        .frame(minHeight: 52)
                        .background(JourneyVisual.lime, in: Capsule())
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.96, hapticStyle: .medium))
                .padding(.top, 8)
                .accessibilityIdentifier("notify.action")
            }
        }
        .foregroundColor(.white)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 14)
        .padding(.vertical, 20)
    }

    // MARK: Switch

    private var switchBar: some View {
        HStack(spacing: 12) {
            Image(systemName: isOn ? "bell.badge.fill" : "bell.slash.fill")
                .contentTransition(.symbolEffect(.replace))
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(isOn ? .black : .white)
                .frame(width: 40, height: 40)
                .background(isOn ? JourneyVisual.lime : Color.white.opacity(0.18), in: Circle())
                .accessibilityHidden(true)
            Text((isOn ? "notify.on" : "notify.off").localized)
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .accessibilityHidden(true)
            Spacer(minLength: 8)
            Toggle("settings.notifications".localized, isOn: $isOn)
                .labelsHidden()
                .tint(JourneyVisual.lime)
                // The bar is black in both themes, and the light switch would vanish on it.
                .environment(\.colorScheme, .dark)
                .accessibilityIdentifier("settings.notifications.masterToggle")
        }
        .padding(.leading, 10)
        .padding(.trailing, 14)
        .frame(minHeight: 62)
        .background(JourneyVisual.black.opacity(0.9), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

// MARK: - Rows

private struct NotificationTopicRow: View {
    let icon: String
    let swatch: JourneyCategorySwatch
    let title: String
    let note: String
    var isOn: Binding<Bool>?
    var id = ""

    var body: some View {
        HStack(spacing: 14) {
            JourneyCategoryIcon(symbol: icon, swatch: swatch, size: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 17, weight: .bold)).foregroundColor(JourneyVisual.primaryText)
                Text(note).font(.system(size: 14, weight: .medium)).foregroundColor(JourneyVisual.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityHidden(isOn != nil)
            Spacer(minLength: 8)
            if let isOn {
                Toggle(title, isOn: isOn)
                    .labelsHidden()
                    .tint(JourneyVisual.lime)
                    .accessibilityHint(note)
                    .accessibilityIdentifier("settings.notifications.topic.\(id)")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 70)
        .accessibilityElement(children: isOn == nil ? .combine : .contain)
    }
}

/// A leaf of a calendar and what comes on that day.
private struct NotificationDateRow: View {
    let reminder: UpcomingReminder
    let title: String
    let note: String

    private var swatch: JourneyCategorySwatch {
        switch reminder.kind {
        case .plan: return JourneyCategoryPalette.lime
        case .document, .deadline: return JourneyCategoryPalette.coral
        case .appointment: return JourneyCategoryPalette.teal
        case .event: return JourneyCategoryPalette.lilac
        case .letters, .digest, .other: return JourneyCategoryPalette.sky
        }
    }

    var body: some View {
        HStack(spacing: 14) {
            VStack(spacing: -2) {
                Text(ReminderDate.month(reminder.date)).font(.system(size: 12, weight: .bold))
                Text(ReminderDate.number(reminder.date)).font(.system(size: 22, weight: .heavy)).tracking(-0.6).monospacedDigit()
            }
            .foregroundColor(swatch.ink)
            .lineLimit(1)
            .frame(width: 46, height: 50)
            .background(swatch.fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(swatch.ink.opacity(0.35), lineWidth: 1.2) }

            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 16, weight: .bold)).foregroundColor(JourneyVisual.primaryText)
                if !note.isEmpty {
                    Text(note).font(.system(size: 14, weight: .medium)).foregroundColor(JourneyVisual.secondaryText).lineLimit(3)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Text(ReminderDate.time(reminder.date))
                .font(.system(size: 14, weight: .bold))
                .monospacedDigit()
                .foregroundColor(JourneyVisual.secondaryText)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(minHeight: 74)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([ReminderDate.day(reminder.date), ReminderDate.time(reminder.date), title, note]
            .filter { !$0.isEmpty }.joined(separator: ", "))
    }
}

// MARK: - Night

/// The day from noon to noon, with the quiet hours in the middle of it.
private struct NotificationNightCard: View {
    let mentionsNews: Bool

    private static let hours = (12..<36).map { $0 % 24 }
    private static let stars: [(x: CGFloat, y: CGFloat, size: CGFloat)] = [
        (0.56, 22, 3), (0.63, 48, 2), (0.71, 18, 2), (0.93, 82, 3), (0.76, 70, 2), (0.96, 26, 2)
    ]
    private let moonlight = Color(red: 1, green: 0.93, blue: 0.72)
    private let now = Calendar.current.component(.hour, from: Date())

    private func isQuiet(_ hour: Int) -> Bool { hour >= QuietHours.start || hour < QuietHours.end }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "moon.stars.fill")
                .font(.system(size: 34, weight: .bold))
                .foregroundColor(moonlight)
                .accessibilityHidden(true)
            Text("notify.night.title".localized)
                .font(Editorial.display(24))
                .tracking(-0.6)
                .foregroundColor(.white)
                .accessibilityAddTraits(.isHeader)
            Text("notify.night.text".localized + (mentionsNews ? " " + "notify.night.news".localized : ""))
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(.white.opacity(0.8))
            hoursBar.padding(.top, 6)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                LinearGradient(colors: [Color(red: 0.05, green: 0.07, blue: 0.19), Color(red: 0.13, green: 0.16, blue: 0.36)],
                               startPoint: .top, endPoint: .bottom)
                GeometryReader { area in
                    ForEach(Self.stars, id: \.x) { star in
                        Circle().fill(moonlight.opacity(0.85))
                            .frame(width: star.size, height: star.size)
                            .position(x: area.size.width * star.x, y: star.y)
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 1) }
    }

    private var hoursBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            PaperworkGrowing(after: 0.3) { progress in
                HStack(spacing: 4) {
                    ForEach(Array(Self.hours.enumerated()), id: \.element) { order, hour in
                        Capsule()
                            .fill(isQuiet(hour) ? Color.white.opacity(0.22) : JourneyVisual.lime)
                            .frame(height: 26)
                            .scaleEffect(y: min(1, max(0.12, progress * 2.2 - Double(order) / 24)))
                            .overlay {
                                if hour == now { Capsule().strokeBorder(.white, lineWidth: 2).padding(-3) }
                            }
                    }
                }
            }
            GeometryReader { area in
                ForEach([QuietHours.start, QuietHours.end], id: \.self) { hour in
                    let place = CGFloat(Self.hours.firstIndex(of: hour) ?? 0) / CGFloat(Self.hours.count)
                    Text(ReminderDate.time(hour: hour))
                        .font(.system(size: 13, weight: .bold))
                        .monospacedDigit()
                        .foregroundColor(.white.opacity(0.8))
                        .fixedSize()
                        .position(x: area.size.width * place, y: 8)
                }
            }
            .frame(height: 16)
        }
        .accessibilityHidden(true)
    }
}

/// Dates in the language of the app, which may differ from the phone's.
private enum ReminderDate {
    private static var locale: Locale { AppLanguage.current.locale }

    /// "завтра, 25 грудня", later "понеділок, 28 грудня".
    static func day(_ date: Date) -> String {
        let calendar = Calendar.current
        guard calendar.isDateInToday(date) || calendar.isDateInTomorrow(date) else {
            return date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(locale))
        }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateStyle = .medium
        formatter.doesRelativeDateFormatting = true
        return formatter.string(from: date) + ", " + date.formatted(.dateTime.day().month(.wide).locale(locale))
    }

    static func time(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    static func time(hour: Int) -> String { "\(hour):00" }

    static func month(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).locale(locale)).replacingOccurrences(of: ".", with: "")
    }

    static func number(_ date: Date) -> String { "\(Calendar.current.component(.day, from: date))" }
}
