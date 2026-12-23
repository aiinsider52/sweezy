//
//  SettledToolsViews.swift
//  sweezy
//
//  Deadline tracker for long-term Swiss residents. It reuses Appointments + Moments data.
//  Taxes and health insurance live in Features/Paperwork.
//

import SwiftUI

// MARK: - Deadline tracker

struct DeadlineTrackerView: View {
    @EnvironmentObject private var appContainer: AppContainer
    @StateObject private var moments = SwissMomentsService()
    @State private var profile: UserProfile?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                Text("tools.deadlines.title".localized)
                    .font(.system(size: 28, weight: .bold, design: .default))
                Text("tools.deadlines.subtitle".localized)
                    .font(.system(size: 15))
                    .foregroundColor(Theme.Colors.textSecondary)

                ForEach(deadlines, id: \.id) { item in
                    HStack(alignment: .top, spacing: Theme.Spacing.md) {
                        Image(systemName: item.icon)
                            .frame(width: 32, height: 32)
                            .background(item.tint.opacity(0.18))
                            .foregroundColor(item.tint)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title).font(.system(size: 16, weight: .semibold))
                            Text(item.subtitle).font(.system(size: 13)).foregroundColor(Theme.Colors.textSecondary)
                        }
                        Spacer()
                        Text(item.daysCopy)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(JourneyVisual.accentText)
                    }
                    .padding(Theme.Spacing.md)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.CornerRadius.lg)
                            .fill(Theme.Colors.adaptiveCard)
                    )
                }
            }
            .padding(Theme.Spacing.md)
        }
        .background(Color.clear)
        .navigationBarTitleDisplayMode(.inline)
        .journeyScreen(.alpine, darkness: 0.68)
        .task {
            self.profile = appContainer.userProfile
            await moments.refresh(profile: self.profile, telemetry: appContainer.telemetry)
        }
    }

    private struct Deadline: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let icon: String
        let tint: Color
        let date: Date
        var daysCopy: String {
            let days = Calendar.current.dateComponents([.day], from: Date(), to: date).day ?? 0
            if days < 0 { return "—" }
            return String(format: "moments.deadline.in_days".localized, days)
        }
    }

    private var deadlines: [Deadline] {
        var items: [Deadline] = []
        // From moments
        for moment in moments.moments {
            items.append(Deadline(
                id: "moment.\(moment.id)",
                title: moment.title,
                subtitle: moment.descriptionMd.split(separator: "\n").first.map(String.init) ?? "",
                icon: "calendar.badge.clock",
                tint: Theme.Colors.accent,
                date: moment.endsAt
            ))
        }
        // Permit expiry
        if let expiry = profile?.permitExpiryDate, expiry > Date() {
            items.append(Deadline(
                id: "permit.expiry",
                title: "Permit \(profile?.permitType.rawValue ?? "") expiry",
                subtitle: "Renewal usually requested 90 days before.",
                icon: "person.text.rectangle",
                tint: Theme.Colors.primary,
                date: expiry
            ))
        }
        return items.sorted { $0.date < $1.date }
    }
}
