import Foundation

/// The two dates of the profile that a person chooses on purpose or leaves empty.
enum ProfileDateKind: String, Identifiable, CaseIterable {
    case arrival
    case permitExpiry

    var id: String { rawValue }
}

extension UserProfile {
    subscript(date kind: ProfileDateKind) -> Date? {
        get { kind == .arrival ? arrivalDate : permitExpiryDate }
        set {
            switch kind {
            case .arrival: arrivalDate = newValue
            case .permitExpiry: permitExpiryDate = newValue
            }
        }
    }

    /// The profile page of version 2.5 filled an empty date with "today" or "in a year" and saved it with
    /// everything else. Its dates carry the time of day down to the fraction of a second, so an invented
    /// date and a chosen one look the same: the person is asked once. Dates saved since then start at midnight.
    var datesToConfirm: [ProfileDateKind] {
        ProfileDateKind.allCases.filter { kind in
            self[date: kind].map(Self.comesFromOldEditor) ?? false
        }
    }

    static func comesFromOldEditor(_ date: Date) -> Bool {
        date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 60) != 0
    }

    static func chosenDate(_ date: Date) -> Date { Calendar.current.startOfDay(for: date) }
}

extension AppContainer {
    /// Saves a date the person has chosen, or `nil` when they removed it.
    func setProfileDate(_ date: Date?, for kind: ProfileDateKind) {
        guard var profile = userProfile else { return }
        profile[date: kind] = date.map(UserProfile.chosenDate)
        userProfile = profile
        if kind == .permitExpiry { LiveActivitiesManager.shared.updatePermitDeadline(profile.permitExpiryDate) }
    }

    /// A permit date changed on a document or a deadline goes to the profile, the only place that keeps it.
    func keepPermitDateInProfile() {
        lifeAdmin.onPermitExpiryChange = { [weak self] date, profileID in
            // Later: the change can come while the profile itself is being published.
            DispatchQueue.main.async {
                guard let self, var profile = self.userProfile, profile.id == profileID,
                      profile.permitExpiryDate != date else { return }
                profile.permitExpiryDate = date
                self.userProfile = profile
                LiveActivitiesManager.shared.updatePermitDeadline(date)
            }
        }
    }
}
