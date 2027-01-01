import SwiftUI

enum BusinessTeamField: Hashable { case name, email }

struct BusinessTeamDraft: Equatable {
    enum Role: String, CaseIterable {
        case manager, staff, viewer

        var title: String { "business.team.role.\(rawValue)".localized }
        /// Managers and staff may do the same; a viewer only looks.
        var rights: String { (self == .viewer ? "business.team.rights.look" : "business.team.rights.work").localized }
        var icon: String {
            switch self {
            case .manager: return "star.fill"
            case .staff: return "hammer.fill"
            case .viewer: return "eye.fill"
            }
        }
        var swatch: JourneyCategorySwatch {
            switch self {
            case .manager: return JourneyCategoryPalette.sand
            case .staff: return JourneyCategoryPalette.teal
            case .viewer: return JourneyCategoryPalette.sky
            }
        }
    }

    var name = ""
    var email = ""
    var role = Role.staff

    var payload: BusinessTeamPayload { BusinessTeamPayload(email: email.trimmed.lowercased(), displayName: name.trimmed, role: role.rawValue) }
}

/// Form for someone who works along: their badge.
struct BusinessTeamEditor: View {
    @ObservedObject var model: BusinessProViewModel
    @ObservedObject var growth: BusinessGrowthModel

    @State private var draft = BusinessTeamDraft()
    @FocusState private var focused: BusinessTeamField?

    private var isEmailRight: Bool { BusinessClientDraft.isEmail(draft.email) }

    var body: some View {
        BusinessForm(
            title: "business.team.title".localized,
            identifier: "business.team",
            steps: [
                .init(field: .name, name: "business.booking.next.name".localized, isDone: !draft.name.trimmed.isEmpty),
                .init(field: .email, name: "business.client.next.email".localized, isDone: isEmailRight)
            ],
            submit: "business.team.submit".localized,
            done: "business.form.added".localized,
            isChanged: draft != BusinessTeamDraft(),
            onTicket: .name,
            planNote: BusinessPlanNote("business.team.full", used: model.team.count, limit: growth.plan?.limits.teamMembers),
            growth: growth,
            focused: $focused,
            save: { await model.problem { await model.addTeam(draft.payload) } }
        ) { form in
            ticket(form)
        } sections: { _ in
            PostingSection("business.team.role".localized, done: true, boxed: false) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        ForEach(BusinessTeamDraft.Role.allCases, id: \.self) { role in
                            PostingTile(title: role.title, icon: role.icon, swatch: role.swatch, isOn: draft.role == role) {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { draft.role = role }
                            }
                            .accessibilityIdentifier("business.team.role.\(role.rawValue)")
                        }
                    }
                    BusinessFormNote(text: draft.role.rights).padding(.horizontal, 4).contentTransition(.opacity)
                }
            }
            PostingSection("Email", done: isEmailRight) {
                BusinessFormRow(
                    icon: "envelope.fill", prompt: "name@example.com", text: $draft.email, field: .email, focused: $focused,
                    limit: BusinessClientDraft.Limit.email, identifier: "business.team.email"
                )
                .keyboardType(.emailAddress)
                .textContentType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                PostingDivider()
                BusinessFormNote(text: "business.team.note".localized).padding(14)
            }
        }
    }

    private func ticket(_ form: BusinessFormGuide) -> some View {
        PostingTicket(
            title: $draft.name,
            prompt: "business.team.name.prompt".localized,
            limit: BusinessClientDraft.Limit.name,
            category: model.profile?.displayName ?? "business.team.badge".localized,
            place: "",
            isFixed: form.isSaved,
            focus: $focused,
            field: .name,
            identifier: "business.team",
            onTitleSubmit: form.next,
            onStubTap: { focused = .email }
        ) {
            BusinessCoverNight { _ in BusinessBadge(name: draft.name, role: draft.role) }
        } stub: {
            BusinessStub(headline: draft.role.title, isAnswered: true, line: draft.email.trimmed.isEmpty ? draft.role.rights : draft.email.trimmed, lines: 2) {
                BusinessStubSign(icon: draft.role.icon)
            }
        }
    }
}

/// A name badge on a lime strap, swinging a little when the role on it changes.
private struct BusinessBadge: View {
    let name: String
    let role: BusinessTeamDraft.Role
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(JourneyVisual.lime).frame(width: 16, height: 26)
            RoundedRectangle(cornerRadius: 4).fill(Color(white: 0.75)).frame(width: 24, height: 9)
            VStack(spacing: 9) {
                Capsule().fill(.black.opacity(0.14)).frame(width: 34, height: 6)
                BusinessGuest(name: name.trimmed.isEmpty ? "?" : name, index: name.trimmed.count, size: 46, hatSize: 40, bobs: false)
                    .padding(.top, 12)
                Label(role.title, systemImage: role.icon)
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundColor(.black)
                    .contentTransition(.opacity)
            }
            .padding(.vertical, 12)
            .frame(width: 142)
            .background(.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(0.3), radius: 14, y: 8)
        }
        .keyframeAnimator(initialValue: 0.0, trigger: role) { badge, angle in
            badge.rotationEffect(.degrees(reduceMotion ? 0 : angle), anchor: .top)
        } keyframes: { _ in
            SpringKeyframe(7, duration: 0.18)
            SpringKeyframe(-5, duration: 0.24)
            SpringKeyframe(0, duration: 0.6, spring: .bouncy)
        }
        .environment(\.colorScheme, .light)
        .accessibilityHidden(true)
    }
}
