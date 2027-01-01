import SwiftUI

// The parts shared by the forms people post with: a listing and an event.

/// Round button in the header of a form.
struct PostingCircleButton: View {
    let icon: String
    let label: String
    let action: () -> Void

    init(_ icon: String, label: String, action: @escaping () -> Void) {
        self.icon = icon
        self.label = label
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(JourneyVisual.primaryText)
                .frame(width: 38, height: 38)
                .background(Theme.Colors.card, in: Circle())
                .overlay(Circle().stroke(JourneyVisual.softBorder))
        }
        .accessibilityLabel(label)
    }
}

/// Close on the left, the name of the page, and one more action on the right.
struct PostingHeader<Trailing: View>: View {
    let title: String
    let closeIcon: String
    let closeLabel: String
    let onClose: () -> Void
    let trailing: Trailing

    init(_ title: String, closeIcon: String = "xmark", closeLabel: String, onClose: @escaping () -> Void, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.closeIcon = closeIcon
        self.closeLabel = closeLabel
        self.onClose = onClose
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 12) {
            PostingCircleButton(closeIcon, label: closeLabel, action: onClose)
            Spacer(minLength: 8)
            Text(title)
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(JourneyVisual.primaryText)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            // Keeps the title in the middle when there is no action.
            ZStack { trailing }.frame(width: 38, height: 38)
        }
        .padding(.top, 6)
        .padding(.bottom, -4)
    }
}

/// The one button at the bottom of a form.
struct PostingBarButton: View {
    enum Look {
        /// Everything is there: this sends it.
        case ready
        /// It is sent.
        case done
        /// Leads to what is missing.
        case next
        /// Nothing to do yet.
        case idle
    }

    let title: String
    let look: Look
    var isBusy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if isBusy { ProgressView().tint(.black) }
                Text(title).contentTransition(.opacity)
                if !isBusy, let icon { Image(systemName: icon).contentTransition(.symbolEffect(.replace)) }
            }
            .font(.system(size: 16, weight: .bold))
            .foregroundColor(ink)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(fill, in: Capsule())
            .festiveSnow(cornerRadius: 26, when: look == .ready || look == .done)
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .medium))
        .disabled(isBusy || look == .idle)
    }

    private var icon: String? {
        switch look {
        case .ready: return "arrow.up.right"
        case .done: return "checkmark"
        case .next: return "arrow.down"
        case .idle: return nil
        }
    }

    private var ink: Color {
        switch look {
        case .ready, .done: return .black
        case .next: return JourneyVisual.pageBackground
        case .idle: return JourneyVisual.secondaryText
        }
    }

    private var fill: Color {
        switch look {
        case .ready, .done: return JourneyVisual.lime
        case .next: return JourneyVisual.primaryText
        case .idle: return JourneyVisual.softSurface
        }
    }
}

struct PostingLabel: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .bold))
            .tracking(0.8)
            .foregroundColor(JourneyVisual.secondaryText)
    }
}

/// A titled part of the form with a lime tick once it is filled in.
struct PostingSection<Content: View>: View {
    let title: String
    let done: Bool
    let optional: Bool
    let boxed: Bool
    let content: Content

    init(_ title: String, done: Bool, optional: Bool = false, boxed: Bool = true, @ViewBuilder content: () -> Content) {
        self.title = title
        self.done = done
        self.optional = optional
        self.boxed = boxed
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                PostingLabel(title)
                if optional {
                    Text("· " + "marketplace.optional".localized)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(JourneyVisual.secondaryText.opacity(0.8))
                }
                Spacer(minLength: 0)
                if done {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.black, JourneyVisual.lime)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: done)
            .padding(.horizontal, 4)

            if boxed {
                VStack(alignment: .leading, spacing: 0) { content }
                    .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(JourneyVisual.softBorder))
            } else {
                content
            }
        }
    }
}

struct PostingDivider: View {
    var body: some View {
        Rectangle().fill(JourneyVisual.softBorder).frame(height: 1).padding(.leading, 14)
    }
}

/// Pill segments on a soft track, iOS segmented-control style.
struct PostingSegmentTrack<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        HStack(spacing: 2) { content }
            .padding(3)
            .background(JourneyVisual.softSurface, in: Capsule())
    }
}

struct PostingSegment: View {
    let title: String
    let icon: String?
    let selected: Bool
    let action: () -> Void

    init(_ title: String, icon: String?, selected: Bool, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.selected = selected
        self.action = action
    }

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { action() }
        } label: {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.system(size: 11, weight: .bold)) }
                Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundColor(selected ? .black : JourneyVisual.primaryText)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .background(selected ? JourneyVisual.lime : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct PostingCategoryChip: View {
    let title: String
    let icon: String
    let swatch: JourneyCategorySwatch
    let selected: Bool
    /// Dashed outline around the category guessed from the title.
    var suggested = false
    let action: () -> Void

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { action() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(selected ? .black : swatch.ink)
                    .frame(minWidth: 16)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(selected ? .black : JourneyVisual.primaryText)
                    .lineLimit(1)
            }
            .padding(.leading, 11)
            .padding(.trailing, 13)
            .frame(height: 36)
            .background(selected ? JourneyVisual.lime : Theme.Colors.card, in: Capsule())
            .overlay(
                Capsule().stroke(
                    suggested ? JourneyVisual.accentStrong.opacity(0.7) : (selected ? Color.clear : JourneyVisual.softBorder),
                    style: StrokeStyle(lineWidth: suggested ? 1.5 : 1, dash: suggested ? [4, 3] : [])
                )
            )
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.96, hapticStyle: .light))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// One of a few big answers with a coloured sign, lime once it is chosen.
struct PostingTile: View {
    let title: String
    let icon: String
    let swatch: JourneyCategorySwatch
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(isOn ? JourneyVisual.lime : swatch.ink)
                    .frame(width: 40, height: 40)
                    .background(isOn ? Color.black : swatch.fill, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                Text(title)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(isOn ? .black : JourneyVisual.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 88)
            .background(isOn ? JourneyVisual.lime : Theme.Colors.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(isOn ? .clear : JourneyVisual.softBorder))
            .festiveSnow(cornerRadius: 20, when: isOn)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.94, hapticStyle: .light))
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The page fading out under the button at the bottom of a form.
struct PostingBarBackground: View {
    /// How far the fade reaches above the bar. Forms leave this much room, so a field being typed in stays clear of it.
    static let fade: CGFloat = 24

    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [JourneyVisual.pageBackground.opacity(0), JourneyVisual.pageBackground], startPoint: .top, endPoint: .bottom)
                .frame(height: Self.fade)
                .offset(y: -Self.fade)
                .padding(.bottom, -Self.fade)
            JourneyVisual.pageBackground
        }
        .ignoresSafeArea(edges: .bottom)
    }
}

/// What is being posted, as others will see it, and the place where it gets its name: the title is typed right on
/// the poster, and the stub below it follows the rest of the form.
struct PostingTicket<Field: Hashable, Cover: View, Stub: View>: View {
    @Environment(\.locale) private var locale

    @Binding var title: String
    let prompt: String
    let limit: Int
    let category: String
    let place: String
    var placeIcon = "mappin"
    /// Set for something that was sent already.
    var status: ListingStatus?
    /// Only to look at: no pencil that promises a change.
    var isFixed = false
    var focus: FocusState<Field?>.Binding
    let field: Field
    let identifier: String
    let onTitleSubmit: () -> Void
    let onStubTap: () -> Void
    @ViewBuilder let cover: Cover
    @ViewBuilder let stub: Stub

    private var isNaming: Bool { focus.wrappedValue == field }

    var body: some View {
        VStack(spacing: 0) {
            poster
            Button(action: onStubTap) {
                stub
                    .frame(minHeight: 96)
                    .background(TicketPart(edge: .bottom).fill(TicketInk.color))
                    .overlay(alignment: .top) { TicketTear() }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("\(identifier).stub")
        }
        .festiveSnow(cornerRadius: 26)
        .shadow(color: .black.opacity(0.14), radius: 18, y: 10)
    }

    private var poster: some View {
        Color.clear
            .frame(height: 236)
            .overlay { cover.accessibilityHidden(true) }
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black.opacity(0.16), location: 0.34),
                        .init(color: .black.opacity(0.66), location: 0.66),
                        .init(color: .black.opacity(0.92), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 10) {
                    badges
                    name
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
            .overlay(alignment: .topTrailing) {
                Image(systemName: title.isEmpty || status != nil ? "pencil" : "checkmark")
                    .font(.system(size: 14, weight: .heavy))
                    .foregroundColor(.black)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 34, height: 34)
                    .background(JourneyVisual.lime, in: Circle())
                    .padding(16)
                    .opacity(isNaming || isFixed ? 0 : 1)
                    .accessibilityHidden(true)
            }
            .overlay(alignment: .topLeading) {
                // What was rejected says so, with the reason, above the poster.
                if let status, status != .rejected {
                    PostedStatusChip(status: status)
                        .padding(16)
                        .padding(.top, 4)
                }
            }
            .clipShape(TicketPart(edge: .top))
            .contentShape(TicketPart(edge: .top))
            .onTapGesture { if !isFixed { focus.wrappedValue = field } }
            .animation(.easeOut(duration: 0.2), value: isNaming)
            .animation(.easeOut(duration: 0.2), value: title.isEmpty)
    }

    private var badges: some View {
        HStack(spacing: 8) {
            Text(category.uppercased(with: locale))
                .font(.system(size: 11, weight: .heavy))
                .tracking(0.6)
                .foregroundColor(.black)
                .lineLimit(1)
                .contentTransition(.interpolate)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(JourneyVisual.lime, in: Capsule())
            if !place.isEmpty {
                Label(place, systemImage: placeIcon)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(.black.opacity(0.35), in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 1))
                    .contentTransition(.opacity)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: place.isEmpty)
    }

    /// While it is typed the name looks the way it is written; after that it turns into the headline of the poster.
    private var name: some View {
        ZStack(alignment: .bottomLeading) {
            if !isFixed {
                TextField(
                    "",
                    text: $title,
                    prompt: Text(prompt).foregroundStyle(.white.opacity(0.6)),
                    axis: .vertical
                )
                .focused(focus, equals: field)
                .submitLabel(.next)
                .font(Editorial.display(26))
                .foregroundColor(.white)
                .tint(JourneyVisual.lime)
                .lineLimit(1...3)
                .opacity(isNaming ? 1 : 0.011)
                .accessibilityLabel("marketplace.field.title".localized)
                .accessibilityIdentifier("\(identifier).title")
                .onChange(of: title) { _, value in
                    // A name is one line, so the return key means "next" here.
                    if value.contains(where: \.isNewline) {
                        title = value.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
                        onTitleSubmit()
                    } else if value.count > limit {
                        title = String(value.prefix(limit))
                    }
                }
            }

            if !isNaming {
                Text((title.isEmpty ? prompt : title).uppercased(with: locale))
                    .font(Editorial.display(32))
                    .tracking(-0.8)
                    .foregroundColor(.white.opacity(title.isEmpty ? 0.75 : 1))
                    .lineLimit(3)
                    .minimumScaleFactor(0.55)
                    .shadow(color: .black.opacity(0.3), radius: 8, y: 2)
                    .allowsHitTesting(false)
                    .accessibilityHidden(!isFixed)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A longer text with what is left to type below it.
struct PostingAboutEditor<Field: Hashable>: View {
    let prompt: String
    @Binding var text: String
    let shortest: Int
    /// Said while the text is still too short.
    var shortHint = "marketplace.field.description_min".localized
    let limit: Int
    var focused: FocusState<Field?>.Binding
    let field: Field
    let identifier: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text(prompt)
                        .font(.system(size: 15))
                        .foregroundColor(JourneyVisual.secondaryText.opacity(0.7))
                        .padding(.horizontal, 14)
                        .padding(.top, 12)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $text)
                    .focused(focused, equals: field)
                    .font(.system(size: 15))
                    .frame(minHeight: 110, maxHeight: 190)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .accessibilityIdentifier(identifier)
                    .id(field)
                    .onChange(of: text) { _, value in
                        if value.count > limit { text = String(value.prefix(limit)) }
                    }
            }

            if !text.isEmpty {
                HStack {
                    if text.trimmingCharacters(in: .whitespacesAndNewlines).count < shortest {
                        Label(shortHint, systemImage: "exclamationmark.circle")
                            .foregroundColor(Theme.Colors.warning)
                    }
                    Spacer()
                    Text(verbatim: "\(text.count)/\(limit)")
                        .foregroundColor(JourneyVisual.secondaryText)
                }
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
            }
        }
    }
}

/// The region, which opens the list of all of them.
struct PostingRegionRow: View {
    let icon: String
    let country: ResidenceCountry
    let code: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(JourneyVisual.accentStrong)
                    .frame(width: 20)
                Text(CountryCatalog.subdivisionName(country: country, code: code))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(JourneyVisual.primaryText)
                Spacer()
                Text(country.subdivisionTitle)
                    .font(.system(size: 13))
                    .foregroundColor(JourneyVisual.secondaryText)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(JourneyVisual.secondaryText)
            }
            .padding(.horizontal, 14)
            .frame(height: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

extension View {
    /// The system leaves the field being typed in just above the keyboard. This brings it to the middle of what is
    /// still visible, once the keyboard has arrived. The title lives on the poster, so the whole poster comes along.
    func revealsField<Field: Hashable>(
        _ focused: FocusState<Field?>.Binding, on page: ScrollViewProxy, title: Field, poster: AnyHashable
    ) -> some View {
        task(id: focused.wrappedValue) {
            guard let field = focused.wrappedValue else { return }
            try? await Task.sleep(for: .milliseconds(320))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                if field == title { page.scrollTo(poster, anchor: .center) } else { page.scrollTo(field, anchor: .center) }
            }
        }
    }
}

extension View {
    /// The forms have no bar at the top, so what is scrolled away fades out below the clock instead of running through it.
    func clearsTheClock() -> some View { modifier(ClockCover()) }
}

private struct ClockCover: ViewModifier {
    @State private var isScrolled = false

    func body(content: Content) -> some View {
        content
            // A sheet starts below the clock and needs no cover.
            .onScrollGeometryChange(for: Bool.self) { $0.contentInsets.top > 20 && $0.contentOffset.y + $0.contentInsets.top > 6 } action: { _, now in isScrolled = now }
            .overlay(alignment: .top) {
                VStack(spacing: 0) {
                    Color.clear
                        .frame(height: 1)
                        .background(JourneyVisual.pageBackground, ignoresSafeAreaEdges: .top)
                    LinearGradient(colors: [JourneyVisual.pageBackground, JourneyVisual.pageBackground.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 14)
                }
                .opacity(isScrolled ? 1 : 0)
                .animation(.easeOut(duration: 0.2), value: isScrolled)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
    }
}
