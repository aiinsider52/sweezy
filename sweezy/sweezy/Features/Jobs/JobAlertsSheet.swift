import SwiftUI
import UserNotifications

/// Whether the phone lets a message through. An alert nobody sees would be an empty promise.
enum JobPush {
    enum State { case on, canTurnOn, blocked }

    static func state() async -> State {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .denied: return .blocked
        case .notDetermined: return .canTurnOn
        default: return NotificationPreference.isEnabled ? .on : .canTurnOn
        }
    }

    @MainActor
    static func turnOn() async {
        NotificationPreference.isEnabled = true
        await SweezyAppDelegate.registerForChatPush()
    }
}

/// What the app looks out for while the person does something else.
struct JobAlertsSheet: View {
    @ObservedObject var store: JobsStore
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var push = JobPush.State.on

    var body: some View {
        PaperworkSheet(icon: "bell.fill", title: "jobs.alert.title".localized) {
            VStack(alignment: .leading, spacing: 12) {
                if push != .on { offCard }
                if let alerts = store.alerts {
                    if alerts.isEmpty {
                        Text("jobs.alert.empty".localized)
                            .jobsFont(17, .medium)
                            .foregroundColor(JourneyVisual.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(alerts) { alert in row(alert).transition(.opacity) }
                } else if store.alertsFailed {
                    JobNote(icon: "wifi.slash", text: "jobs.alert.failed".localized, isWarning: true)
                    Button { Task { await store.reloadAlerts() } } label: { JobSecondLabel(title: "jobs.state.retry".localized) }
                        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
                } else {
                    SkeletonRow(showsThumbnail: false).shimmering()
                }
            }
            .animation(.snappy, value: store.alerts)
        }
        .jobNotices(store)
        .task { await store.reloadAlerts() }
        .task(id: scenePhase) {
            push = await JobPush.state()
        }
    }

    private var offCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("jobs.alert.off.title".localized, systemImage: "bell.slash.fill")
                .jobsFont(18, .heavy, relativeTo: .headline)
                .foregroundColor(.white)
            Button {
                if push == .blocked {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                } else {
                    Task {
                        await JobPush.turnOn()
                        push = await JobPush.state()
                    }
                }
            } label: { JobMainLabel(title: (push == .blocked ? "jobs.alert.off.action" : "jobs.alert.turn_on").localized, isLime: true) }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
                .accessibilityIdentifier("jobs.alert.turn_on")
        }
        .padding(18)
        .background(PaperworkStyle.ink, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private func row(_ alert: APIClient.JobAlert) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(alert.name).jobsFont(18, .heavy, relativeTo: .headline).foregroundColor(JourneyVisual.primaryText)
                Text(place(of: alert)).jobsFont(15, .medium, relativeTo: .subheadline).foregroundColor(JourneyVisual.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 4)
            Toggle("", isOn: Binding { alert.enabled } set: { isOn in Task { await store.setAlert(alert, enabled: isOn) } })
                .labelsHidden()
                .tint(JourneyVisual.accentStrong)
                .accessibilityLabel(alert.name)
            Button { Task { await store.deleteAlert(alert) } } label: {
                Image(systemName: "trash").jobsFont(16, .bold).foregroundColor(JourneyVisual.secondaryText).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("jobs.alert.delete".localized)
            .accessibilityIdentifier("jobs.alert.delete.\(alert.id)")
        }
        .jobsCard(radius: 26, padding: 16)
    }

    private func place(of alert: APIClient.JobAlert) -> String {
        guard let country = ResidenceCountry(rawValue: alert.country ?? APIClient.countryCode) else { return "" }
        return alert.canton.map { CountryCatalog.subdivisionName(country: country, code: $0) } ?? country.name
    }
}
