import SwiftUI

// The parts shared by the pages about what one has posted already: my events, my listings, and the forms that change them.

/// Something of one's own as a ticket: the poster others see, where it stands, and what can be done about it on the stub.
struct PostedTicket<Cover: View, Stub: View>: View {
    @Environment(\.locale) private var locale

    let title: String
    let place: String
    var placeIcon = "mappin"
    let status: ListingStatus
    let views: Int
    let rejectionReason: String?
    /// The first one gets the larger picture.
    let isLead: Bool
    /// The date has passed.
    var isOver = false
    /// "events.mine" or "listings.mine", and the id: the buttons are named after them.
    let identifier: (page: String, id: String)
    let onOpen: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    @ViewBuilder let cover: Cover
    @ViewBuilder let stub: Stub

    var body: some View {
        VStack(spacing: 0) {
            Button(action: onOpen) { poster }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.985, hapticStyle: .light))
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("\(identifier.page).open.\(identifier.id)")
            VStack(spacing: 0) {
                stub.accessibilityElement(children: .combine)
                if status == .rejected, let reason = rejectionReason?.nilIfBlank {
                    rejection(reason)
                }
                actions
            }
            .background(TicketPart(edge: .bottom).fill(TicketInk.color))
            .overlay(alignment: .top) { TicketTear() }
        }
        .festiveSnow(cornerRadius: 26, when: isLead)
        .shadow(color: .black.opacity(0.12), radius: 14, y: 8)
    }

    private var poster: some View {
        Color.clear
            .frame(height: isLead ? 210 : 150)
            .overlay { cover.saturation(isOver ? 0 : 1).accessibilityHidden(true) }
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.12), location: 0),
                        .init(color: .black.opacity(0.2), location: 0.3),
                        .init(color: .black.opacity(0.9), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title.uppercased(with: locale))
                        .font(Editorial.display(isLead ? 28 : 22))
                        .tracking(-0.5)
                        .foregroundColor(.white)
                        .lineLimit(isLead ? 3 : 2)
                        .minimumScaleFactor(0.7)
                        .multilineTextAlignment(.leading)
                        .shadow(color: .black.opacity(0.3), radius: 8, y: 2)
                    Label(place, systemImage: placeIcon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white.opacity(0.85))
                        .lineLimit(1)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 18)
            }
            .overlay(alignment: .top) {
                HStack {
                    PostedStatusChip(status: status, isOver: isOver)
                    Spacer(minLength: 8)
                    if status == .approved, views > 0 { viewCount }
                }
                .padding(14)
                .padding(.top, isLead ? 6 : 0)
            }
            .clipShape(TicketPart(edge: .top))
            .contentShape(TicketPart(edge: .top))
    }

    private var viewCount: some View {
        HStack(spacing: 5) {
            Image(systemName: "eye.fill").font(.system(size: 10, weight: .bold))
            Text(verbatim: "\(views)").font(.system(size: 12, weight: .bold).monospacedDigit())
        }
        .foregroundColor(.white)
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(.black.opacity(0.45), in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("journey.event.views_count".localized(with: views))
    }

    private func rejection(_ reason: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: "exclamationmark.bubble.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Color(red: 1, green: 0.5, blue: 0.47))
            Text(reason)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.white.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color(red: 1, green: 0.25, blue: 0.22).opacity(0.18), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
        .accessibilityElement(children: .combine)
    }

    private var actions: some View {
        let needsChange = status == .rejected && !isOver
        return HStack(spacing: 8) {
            Button(action: onEdit) {
                Label((needsChange ? "posting.fix" : "marketplace.edit").localized, systemImage: "pencil")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(needsChange ? .black : .white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(needsChange ? JourneyVisual.lime : .white.opacity(0.12), in: Capsule())
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
            .accessibilityIdentifier("\(identifier.page).edit.\(identifier.id)")
            Button(action: onDelete) {
                Image(systemName: "trash")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white.opacity(0.85))
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.12), in: Circle())
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.94, hapticStyle: .light))
            .accessibilityLabel("common.delete".localized)
            .accessibilityIdentifier("\(identifier.page).delete.\(identifier.id)")
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
    }
}

enum TicketInk {
    /// Black on the white page; a shade lighter than the page in the dark theme, or the stub would disappear.
    static let color = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.105, green: 0.115, blue: 0.105, alpha: 1)
            : UIColor(red: 0.025, green: 0.03, blue: 0.025, alpha: 1)
    })
}

/// The dotted line where the stub comes off.
struct TicketTear: View {
    var body: some View {
        TearLine()
            .stroke(.white.opacity(0.32), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [2, 6]))
            .frame(height: 1)
            .padding(.horizontal, 20)
            .accessibilityHidden(true)
    }
}

private struct TearLine: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}

/// Where something of one's own stands: lime is on show, white waits, red needs a change.
struct PostedStatusChip: View {
    let status: ListingStatus
    /// The date has passed, so the state of the review no longer matters.
    var isOver = false

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 10, weight: .heavy))
            Text(title).font(.system(size: 12, weight: .bold))
        }
        .lineLimit(1)
        .foregroundColor(ink)
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(fill, in: Capsule())
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        if isOver { return "events.mine.over".localized }
        switch status {
        case .approved: return "posting.live".localized
        case .pending: return "posting.pending".localized
        case .rejected: return "posting.rejected".localized
        }
    }

    private var icon: String {
        if isOver { return "clock.arrow.circlepath" }
        switch status {
        case .approved: return "checkmark"
        case .pending: return "hourglass"
        case .rejected: return "exclamationmark"
        }
    }

    private var ink: Color { isOver || status == .rejected ? .white : .black }

    private var fill: Color {
        if isOver { return .black.opacity(0.55) }
        switch status {
        case .approved: return JourneyVisual.lime
        case .pending: return .white
        case .rejected: return Color(red: 0.84, green: 0.16, blue: 0.16)
        }
    }
}

/// "All" and the states that are there, each with its count, so a filter never leads to an empty page.
struct PostedStatusFilter: View {
    let statuses: [ListingStatus]
    @Binding var selected: ListingStatus?

    private var present: [ListingStatus] { [.approved, .pending, .rejected].filter(statuses.contains) }

    var body: some View {
        if present.count > 1 {
            ScrollViewReader { row in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        chip("posting.all", nil)
                        ForEach(present, id: \.self) { status in
                            switch status {
                            case .approved: chip("posting.live_many", status)
                            case .pending: chip("posting.pending", status)
                            case .rejected: chip("posting.rejected_many", status)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .onChange(of: selected) { _, status in
                    withAnimation(.easeInOut(duration: 0.3)) { row.scrollTo(status, anchor: .center) }
                }
            }
            .padding(.horizontal, -16)
        }
    }

    private func chip(_ title: String, _ status: ListingStatus?) -> some View {
        let isOn = selected == status
        let count = status == nil ? statuses.count : statuses.count { $0 == status }
        return Button {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { selected = status }
        } label: {
            HStack(spacing: 6) {
                Text(title.localized).font(.system(size: 13, weight: .semibold))
                Text(verbatim: "\(count)")
                    .font(.system(size: 12, weight: .heavy).monospacedDigit())
                    .opacity(0.6)
                    .contentTransition(.numericText())
            }
            .lineLimit(1)
            .foregroundColor(isOn ? .black : JourneyVisual.primaryText)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(isOn ? JourneyVisual.lime : Theme.Colors.card, in: Capsule())
            .overlay(Capsule().stroke(isOn ? Color.clear : JourneyVisual.softBorder))
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.96, hapticStyle: .light))
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .id(status)
    }
}

/// Two blank tickets while the list loads.
struct PostedTicketsPlaceholder: View {
    var body: some View {
        VStack(spacing: 18) {
            ForEach([210, 150], id: \.self) { (height: CGFloat) in
                VStack(spacing: 0) {
                    TicketPart(edge: .top).fill(JourneyVisual.softBorder).frame(height: height)
                    TicketPart(edge: .bottom).fill(JourneyVisual.softSurface).frame(height: 154)
                }
            }
        }
        .shimmering()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("common.loading".localized)
    }
}

// MARK: - Changing it

/// Why it was turned down, before anything else in the form: this is what the author came to change.
struct PostedRejectionCard: View {
    let title: String
    let reason: String?
    let hint: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: "exclamationmark.bubble.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(Theme.Colors.error)
            if let reason = reason?.nilIfBlank {
                Text(reason)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(JourneyVisual.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(hint)
                .font(.system(size: 13))
                .foregroundColor(JourneyVisual.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.Colors.error.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.Colors.error.opacity(0.3)))
        .accessibilityElement(children: .combine)
    }
}

/// What the server does not let the author change: shown, but with a lock.
struct PostedLockedRow: View {
    let icon: String
    let text: String
    var detail: String?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(JourneyVisual.secondaryText)
                .frame(width: 20)
            Text(text)
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(JourneyVisual.secondaryText)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            if let detail {
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .lineLimit(1)
            }
            Image(systemName: "lock.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(JourneyVisual.secondaryText.opacity(0.7))
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 14)
        .frame(height: 50)
        .accessibilityElement(children: .combine)
    }
}

/// What was changed so far, and the button that saves it or leads to what stands in the way.
struct PostedSaveBar: View {
    /// The names of the changed parts, as they read after "Changed:".
    let changed: [String]
    /// The name of the first change that cannot be saved, as it reads after "Next:".
    let problem: String?
    /// Saving sends it to the review once more.
    let isRejected: Bool
    let isSaving: Bool
    /// "events.edit" or "listings.edit".
    let identifier: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            if !changed.isEmpty {
                Text("posting.changed".localized(with: changed.joined(separator: ", ")))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .transition(.opacity)
                    .accessibilityIdentifier("\(identifier).changed")
            }
            PostingBarButton(
                title: title,
                look: changed.isEmpty ? .idle : (problem == nil ? .ready : .next),
                isBusy: isSaving,
                action: action
            )
            .accessibilityIdentifier("\(identifier).save")
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(alignment: .top) { PostingBarBackground() }
        .animation(.easeOut(duration: 0.25), value: changed)
        .animation(.easeOut(duration: 0.25), value: problem)
    }

    private var title: String {
        if let problem { return "posting.next".localized(with: problem) }
        return (isRejected ? "posting.resend" : "marketplace.save_changes").localized
    }
}

/// The round button that puts everything back, there once something was changed.
struct PostedUndoButton: View {
    let isShown: Bool
    let identifier: String
    let action: () -> Void

    var body: some View {
        if isShown {
            PostingCircleButton("arrow.uturn.backward", label: "posting.undo".localized) {
                withAnimation(.easeInOut(duration: 0.25)) { action() }
            }
            .transition(.scale.combined(with: .opacity))
            .accessibilityIdentifier("\(identifier).undo")
        }
    }
}

extension View {
    /// Asks before a form with changes is closed without saving them.
    func asksToDiscard(_ isAsking: Binding<Bool>, discard: @escaping () -> Void) -> some View {
        alert("posting.discard_title".localized, isPresented: isAsking) {
            Button("posting.discard".localized, role: .destructive, action: discard)
            Button("posting.stay".localized, role: .cancel) {}
        }
    }
}
