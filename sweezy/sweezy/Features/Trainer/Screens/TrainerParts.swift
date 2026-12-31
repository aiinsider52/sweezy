import SwiftUI

// MARK: Text

private struct TrainerFont: ViewModifier {
    let size: CGFloat
    let weight: Font.Weight
    let most: CGFloat
    @ScaledMetric(relativeTo: .body) private var unit: CGFloat = 100

    func body(content: Content) -> some View {
        content.font(.system(size: size * min(unit / 100, most), weight: weight))
    }
}

extension View {
    /// A size that grows with the text size of the iPhone. People come here to read German, so it must be readable for all.
    func trainerFont(_ size: CGFloat, _ weight: Font.Weight = .medium, most: CGFloat = 2.2) -> some View {
        modifier(TrainerFont(size: size, weight: weight, most: most))
    }

    /// Big headings grow less, otherwise one word fills the screen.
    func trainerHeading(_ size: CGFloat) -> some View {
        modifier(TrainerFont(size: size, weight: .black, most: 1.4)).tracking(size > 24 ? -0.8 : -0.3).fixedSize(horizontal: false, vertical: true)
    }

    /// White card with a hairline. The colour is see-through in the dark, so the page colour lies under it.
    func trainerCard(_ surface: Color = JourneyVisual.elevatedSurface, radius: CGFloat = 22, border: Bool = true) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(surface, in: shape)
            .background(JourneyVisual.pageBackground, in: shape)
            .overlay { if border { shape.strokeBorder(JourneyVisual.softBorder, lineWidth: 1.5) } }
    }
}

// MARK: Buttons

/// The wide button at the bottom of a page.
struct TrainerButtonLabel: View {
    enum Look { case lime, black, plain, onBlack }

    let title: String
    var icon: String?
    var look = Look.lime
    @Environment(\.colorScheme) private var colorScheme

    private var foreground: Color {
        switch look {
        case .lime: return .black
        case .black: return colorScheme == .dark ? .black : .white
        case .plain: return JourneyVisual.primaryText
        case .onBlack: return .white
        }
    }

    private var background: Color {
        switch look {
        case .lime: return JourneyVisual.lime
        case .black: return colorScheme == .dark ? .white : JourneyVisual.black
        case .plain: return JourneyVisual.softSurface
        case .onBlack: return PaperworkStyle.inkRaised
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            if let icon { Image(systemName: icon) }
            Text(title).multilineTextAlignment(.center).minimumScaleFactor(0.8)
        }
        .trainerFont(17, .heavy, most: 1.5)
        .foregroundColor(foreground)
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 58)
        .background(background, in: Capsule())
        .contentShape(Capsule())
    }
}

/// A round button of 46 points, like in the CV builder.
struct TrainerRoundButton: View {
    let icon: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .bold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundColor(JourneyVisual.primaryText)
                .frame(width: 46, height: 46)
                .background(JourneyVisual.pageBackground.opacity(0.94), in: Circle())
                .overlay { Circle().strokeBorder(JourneyVisual.softBorder, lineWidth: 1) }
                .contentShape(Circle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.92, hapticStyle: .light))
        .accessibilityLabel(label)
    }
}

/// Reads one German sentence.
struct TrainerSpeakerButton: View {
    let sentence: String
    var isPlaying = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "speaker.wave.2.fill")
                .symbolEffect(.variableColor.iterative, isActive: isPlaying)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(.black)
                .frame(width: 38, height: 38)
                .background(JourneyVisual.lime, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.9, hapticStyle: .light))
        .accessibilityLabel("trainer.voice.listen".trainer)
        .accessibilityValue(sentence)
    }
}

// MARK: Pictures

/// A photo with its name on it. The dark part grows from the bottom, so the text is readable on every picture.
struct TrainerPhotoCard<Label: View>: View {
    let picture: String
    var radius: CGFloat = 28
    var focusY: CGFloat = 0.15
    @ViewBuilder let label: Label

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        label
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .background {
                LinearGradient(
                    stops: [.init(color: .clear, location: 0.2), .init(color: .black.opacity(0.5), location: 0.6), .init(color: .black.opacity(0.86), location: 1)],
                    startPoint: .top, endPoint: .bottom
                )
            }
            .background { FocusedSceneImage(name: picture, focusY: focusY) }
            .cropped(to: shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.2), lineWidth: 1))
            .contentShape(shape)
    }
}

// MARK: Rows

struct TrainerRow: View {
    let icon: String
    let title: String
    var text: String?
    /// How many things wait behind this row.
    var badge: Int?

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(JourneyVisual.primaryText)
                .frame(width: 44, height: 44)
                .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).trainerFont(17, .heavy).foregroundColor(JourneyVisual.primaryText)
                if let text { Text(text).trainerFont(14).foregroundColor(JourneyVisual.secondaryText) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .multilineTextAlignment(.leading)
            if let badge, badge > 0 {
                Text(verbatim: "\(badge)")
                    .trainerFont(15, .heavy, most: 1.6)
                    .foregroundColor(.black)
                    .padding(.horizontal, 11)
                    .frame(minHeight: 30)
                    .background(JourneyVisual.lime, in: Capsule())
                    .accessibilityHidden(true)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(JourneyVisual.secondaryText)
        }
        .padding(.vertical, 13)
        .contentShape(Rectangle())
    }
}

struct TrainerSectionTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .trainerFont(20, .heavy, most: 1.5)
            .foregroundColor(JourneyVisual.primaryText)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: Week

struct TrainerWeek: View {
    let days: [TrainerStore.WeekDay]
    @Environment(\.locale) private var locale

    private var done: Int { days.filter(\.isDone).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("trainer.week.title".trainer).trainerFont(17, .heavy).foregroundColor(JourneyVisual.primaryText)
                Text(done == 0 ? "trainer.week.empty".trainer : "trainer.week.days".trainer(done))
                    .trainerFont(14).foregroundColor(JourneyVisual.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 0) {
                ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                    dot(day)
                        .paperworkPops(after: 0.2 + Double(index) * 0.04)
                    if index < days.count - 1 { Spacer(minLength: 2) }
                }
            }
        }
        .padding(18)
        .trainerCard()
    }

    private func dot(_ day: TrainerStore.WeekDay) -> some View {
        ZStack {
            Circle().fill(day.isDone ? JourneyVisual.lime : JourneyVisual.softSurface)
            if day.isToday { Circle().strokeBorder(JourneyVisual.primaryText, lineWidth: 2) }
            if day.isDone {
                Image(systemName: "checkmark").font(.system(size: 13, weight: .black)).foregroundColor(.black)
            } else {
                Text(letter(day.date)).font(.system(size: 13, weight: .bold)).foregroundColor(day.isToday ? JourneyVisual.primaryText : JourneyVisual.secondaryText)
            }
        }
        .frame(width: 36, height: 36)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day.isDone ? "trainer.week.done".trainer(name(day.date)) : name(day.date))
        .accessibilityAddTraits(day.isToday ? .isSelected : [])
    }

    private func letter(_ date: Date) -> String { formatted(date, "EEEEE").uppercased() }
    private func name(_ date: Date) -> String { formatted(date, "EEEE") }

    private func formatted(_ date: Date, _ format: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = AppLanguage.current.locale
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}

// MARK: Words in tiles

/// What the phone heard: lime for clear words, light lime for almost, grey for the ones to say again.
struct TrainerHeardWords: View {
    let match: SpokenMatch

    var body: some View {
        FlowLayout(spacing: 7) {
            ForEach(Array(match.words.enumerated()), id: \.offset) { index, word in
                Text(word.text)
                    .trainerFont(18, .bold, most: 1.7)
                    .foregroundColor(word.state == .missed ? JourneyVisual.secondaryText : .black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(color(word.state), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: word.state == .heard ? [] : [5, 4]))
                            .foregroundColor(word.state == .heard ? .clear : JourneyVisual.secondaryText.opacity(0.6))
                    }
                    .paperworkPops(after: Double(index) * 0.05)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(match.isPerfect ? "trainer.heard.all".trainer
                            : "trainer.heard.some".trainer + ": " + match.words.filter { $0.state == .missed }.map(\.text).joined(separator: ", "))
    }

    private func color(_ state: SpokenMatch.State) -> Color {
        switch state {
        case .heard: return JourneyVisual.lime
        case .almost: return Color(red: 0.89, green: 0.98, blue: 0.62)
        case .missed: return JourneyVisual.softSurface
        }
    }
}

/// "French" beside a word that is not German.
struct TrainerLanguageTag: View {
    let language: String

    var body: some View {
        if language != "de" {
            Text("trainer.language.\(language)".trainer)
                .trainerFont(11, .bold, most: 1.6)
                .foregroundColor(JourneyVisual.secondaryText)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(JourneyVisual.softSurface, in: Capsule())
        }
    }
}

/// Bars that fill up, one for every answer or task.
struct TrainerBars: View {
    let done: Int
    let total: Int
    var current: Int?

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<max(total, 1), id: \.self) { index in
                Capsule()
                    .fill(index < done ? JourneyVisual.lime : JourneyVisual.softBorder)
                    .overlay { if index == current { Capsule().strokeBorder(JourneyVisual.primaryText, lineWidth: 1.5) } }
                    .frame(height: index == current ? 9 : 7)
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.75), value: done)
        .accessibilityHidden(true)
    }
}

// MARK: When a conversation cannot start

/// Why there is no conversation right now. It always leaves something to do.
enum TrainerObstacle: Equatable {
    case offline, notYet, unavailable, weekUsedUp(plusDaily: Int), dayUsedUp

    var title: String {
        switch self {
        case .offline: return "trainer.error.offline.title".trainer
        case .notYet: return "trainer.not_yet.title".trainer
        case .unavailable: return "trainer.error.unavailable".trainer
        case .weekUsedUp: return "trainer.quota.free_empty.title".trainer
        case .dayUsedUp: return "trainer.quota.plus_empty.title".trainer
        }
    }

    var text: String? {
        switch self {
        case .offline: return "trainer.error.offline.text".trainer
        case .notYet: return "trainer.not_yet.text".trainer
        case .unavailable: return nil
        case .weekUsedUp(let plusDaily): return Self.weekText(plusDaily: plusDaily)
        case .dayUsedUp: return "trainer.quota.plus_empty.text".trainer
        }
    }

    static func weekText(plusDaily: Int) -> String {
        Sales.isOpen ? "trainer.quota.free_empty.text".trainer(plusDaily) : "limit.trainer.text".localized
    }

    var pose: SweezyCompanionPose {
        switch self {
        case .offline, .unavailable: return .documents
        case .notYet: return .guide
        case .weekUsedUp, .dayUsedUp: return .celebrate
        }
    }
}

struct TrainerObstacleCard: View {
    let obstacle: TrainerObstacle
    /// `nil` where the person is already doing tasks.
    var openTasks: (() -> Void)?
    var openPlus: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(obstacle.title).trainerFont(18, .heavy, most: 1.6).foregroundColor(.white)
                    if let text = obstacle.text { Text(text).trainerFont(15).foregroundColor(PaperworkStyle.inkSecondary) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                picture
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 10) {
                if let openTasks {
                    Button(action: openTasks) { label("trainer.quota.do_tasks".trainer, isLime: true) }
                        .accessibilityIdentifier("trainer.obstacle.tasks")
                }
                if Sales.isOpen, case .weekUsedUp = obstacle {
                    Button(action: openPlus) { label("trainer.quota.see_plus".trainer, isLime: false) }
                        .accessibilityIdentifier("trainer.obstacle.plus")
                }
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.96, hapticStyle: .light))
        }
        .padding(18)
        .background(PaperworkStyle.ink, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("trainer.obstacle")
    }

    @ViewBuilder private var picture: some View {
        if obstacle == .offline {
            Image("spot-offline").resizable().scaledToFit().frame(width: 84, height: 84).accessibilityHidden(true)
        } else {
            PaperworkMascot(pose: obstacle.pose, size: 92)
        }
    }

    private func label(_ title: String, isLime: Bool) -> some View {
        Text(title)
            .trainerFont(15, .heavy, most: 1.5)
            .foregroundColor(isLime ? .black : .white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(isLime ? JourneyVisual.lime : PaperworkStyle.inkRaised, in: Capsule())
            .contentShape(Capsule())
    }
}

/// "Conversations left this week: 1 of 2". Nothing until the server has answered.
struct TrainerQuotaLine: View {
    @ObservedObject var quotaStore = TrainerQuotaStore.shared

    var body: some View {
        if let quota = quotaStore.quota {
            Text((quota.isPlus ? "trainer.quota.plus" : "trainer.quota.free").trainer(quota.left, quota.limit))
                .trainerFont(14, .semibold)
                .foregroundColor(JourneyVisual.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("trainer.quota")
        }
    }
}
