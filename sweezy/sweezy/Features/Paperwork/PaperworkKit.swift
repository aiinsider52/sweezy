import SwiftUI

/// Building blocks shared by the tax and health insurance screens: big numbers and shapes first, words second.
enum PaperworkStyle {
    /// Black cards and the road. Slightly lifted in dark mode so they stay visible on the black page.
    static let ink = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.105, green: 0.12, blue: 0.095, alpha: 1)
            : UIColor(red: 0.025, green: 0.03, blue: 0.025, alpha: 1)
    })
    /// A panel on top of an ink card.
    static let inkRaised = Color(red: 0.16, green: 0.18, blue: 0.145)
    static let inkSecondary = Color(red: 0.79, green: 0.80, blue: 0.77)
    static let limeSecondary = Color(red: 0.17, green: 0.20, blue: 0.06)
}

// MARK: - Buttons

struct PaperworkButtonLabel: View {
    let title: String
    var icon = "arrow.right"
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Image(systemName: icon)
                .foregroundColor(colorScheme == .dark ? .black : JourneyVisual.lime)
        }
        .font(.system(size: 17, weight: .heavy))
        .foregroundColor(colorScheme == .dark ? .black : .white)
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, minHeight: 58)
        .background(colorScheme == .dark ? Color.white : JourneyVisual.black, in: Capsule())
        .festiveSnow(cornerRadius: 29)
        .contentShape(Capsule())
    }
}

/// Puts a date into "My deadlines" once and says so. The app then reminds 30, 7 and 1 day before.
struct PaperworkReminderButton: View {
    enum Look { case circle, wide }

    let kind: DeadlineKind
    let title: String
    let date: Date
    var look: Look = .wide
    @EnvironmentObject private var appContainer: AppContainer
    @State private var saved = false

    var body: some View {
        Button(action: save) {
            switch look {
            case .circle:
                Image(systemName: saved ? "checkmark" : "bell.fill")
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.bounce, value: saved)
                    .font(.system(size: 19, weight: .bold))
                    .foregroundColor(.black)
                    .frame(width: 58, height: 58)
                    .background(JourneyVisual.lime, in: Circle())
            case .wide:
                HStack(spacing: 10) {
                    Image(systemName: saved ? "checkmark" : "bell.fill")
                        .contentTransition(.symbolEffect(.replace))
                        .symbolEffect(.bounce, value: saved)
                    Text((saved ? "paperwork.reminder.saved" : "paperwork.reminder.add").localized)
                }
                .font(.system(size: 17, weight: .heavy))
                .foregroundColor(.black)
                .frame(maxWidth: .infinity, minHeight: 58)
                .background(JourneyVisual.lime, in: Capsule())
                .festiveSnow(cornerRadius: 29)
            }
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
        .disabled(saved)
        .accessibilityLabel((saved ? "paperwork.reminder.saved" : "paperwork.reminder.add").localized)
        .accessibilityIdentifier("paperwork.reminder")
        .onAppear { saved = Self.isSaved(title: title, date: date, in: appContainer.lifeAdmin.expiryItems) }
    }

    static func isSaved(title: String, date: Date, in items: [ExpiryItem]) -> Bool {
        items.contains { $0.title == title && PaperworkDate.calendar.isDate($0.date, inSameDayAs: date) }
    }

    private func save() {
        guard !saved else { return }
        if !Self.isSaved(title: title, date: date, in: appContainer.lifeAdmin.expiryItems) {
            appContainer.lifeAdmin.saveDeadline(kind: kind, title: title, date: date)
        }
        saved = true
        Task { @MainActor in
            let service = appContainer.notificationService
            await service.refreshAuthorizationStatus()
            if service.authorizationStatus == .notDetermined { _ = await service.requestPermission() }
            appContainer.lifeAdmin.scheduleReminderSync()
        }
    }
}

// MARK: - Dates

/// A torn-off calendar page.
struct PaperworkCalendarTile: View {
    let date: Date
    var arrivesAfter = 0.25

    var body: some View {
        VStack(spacing: 0) {
            Text(verbatim: String(PaperworkDate.calendar.component(.year, from: date)))
                .font(.system(size: 13, weight: .heavy))
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(JourneyVisual.coral)
            Text(verbatim: String(PaperworkDate.calendar.component(.day, from: date)))
                .font(.system(size: 42, weight: .black))
                .tracking(-1.5)
                .padding(.top, 2)
            Text(PaperworkDate.monthOnly(date))
                .font(.system(size: 14, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 6)
                .padding(.bottom, 9)
        }
        .foregroundColor(.black)
        .frame(width: 98)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .paperworkFlips(after: arrivesAfter)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PaperworkDate.full(date))
    }
}

/// Days left, with the used-up part of the year around it.
struct PaperworkDaysRing: View {
    let days: Int
    var size: CGFloat = 112
    var arrivesAfter = 0.3

    var body: some View {
        PaperworkGrowing(after: arrivesAfter, animation: .timingCurve(0.2, 0.7, 0.2, 1, duration: 0.95)) { ring($0) }
            .padding(5)
            .frame(width: size, height: size)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(days) \(PaperworkDate.dayWord(days))")
    }

    private func ring(_ progress: Double) -> some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.16), lineWidth: 10)
            Circle()
                .trim(from: 0, to: min(1, max(0.03, 1 - Double(days) / 365)) * progress)
                .stroke(JourneyVisual.lime, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                PaperworkCounter(value: Double(days) * progress)
                    .font(.system(size: 35, weight: .black))
                    .tracking(-1)
                    .foregroundColor(.white)
                Text(PaperworkDate.dayWord(days))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(PaperworkStyle.inkSecondary)
            }
        }
    }
}

// MARK: - Tiles

/// A sheet of paper with a folded corner. Lime and ticked once the person has it.
struct PaperworkPaperTile: View {
    let title: String
    let icon: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topLeading) {
                FoldedPaperShape()
                    .fill(isOn ? JourneyVisual.lime : JourneyVisual.softSurface)
                FoldedCornerShape()
                    .fill(isOn ? Color(red: 0.62, green: 0.81, blue: 0) : JourneyVisual.primaryText.opacity(0.14))
                Image(systemName: icon)
                    .font(.system(size: 25, weight: .semibold))
                    .padding(16)
                HStack(alignment: .bottom, spacing: 6) {
                    Text(title)
                        .font(.system(size: 17, weight: .heavy))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    ZStack {
                        if isOn {
                            Image(systemName: "checkmark")
                                .font(.system(size: 12, weight: .black))
                                .foregroundColor(JourneyVisual.lime)
                                .frame(width: 26, height: 26)
                                .background(Color.black, in: Circle())
                                .transition(.scale(scale: 0.2).combined(with: .opacity))
                        } else {
                            Circle().strokeBorder(JourneyVisual.secondaryText, lineWidth: 2)
                        }
                    }
                    .frame(width: 26, height: 26)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 13)
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .foregroundColor(isOn ? .black : JourneyVisual.primaryText)
            .frame(height: 114)
            .contentShape(Rectangle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.96, hapticStyle: .light))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }
}

private let foldSize: CGFloat = 28

private struct FoldedPaperShape: Shape {
    func path(in rect: CGRect) -> Path {
        let r: CGFloat = 20
        var path = Path()
        path.move(to: CGPoint(x: r, y: 0))
        path.addLine(to: CGPoint(x: rect.maxX - foldSize, y: 0))
        path.addLine(to: CGPoint(x: rect.maxX, y: foldSize))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: r, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: 0, y: rect.maxY - r), control: CGPoint(x: 0, y: rect.maxY))
        path.addLine(to: CGPoint(x: 0, y: r))
        path.addQuadCurve(to: CGPoint(x: r, y: 0), control: .zero)
        return path
    }
}

private struct FoldedCornerShape: Shape {
    func path(in rect: CGRect) -> Path {
        let r: CGFloat = 8
        let x = rect.maxX - foldSize
        var path = Path()
        path.move(to: CGPoint(x: x, y: 0))
        path.addLine(to: CGPoint(x: rect.maxX, y: foldSize))
        path.addLine(to: CGPoint(x: x + r, y: foldSize))
        path.addQuadCurve(to: CGPoint(x: x, y: foldSize - r), control: CGPoint(x: x, y: foldSize))
        path.closeSubpath()
        return path
    }
}

/// One answer in a question: a big picture or letter and one short label.
struct PaperworkChoiceCard<Mark: View>: View {
    let title: String
    var subtitle: String? = nil
    let isSelected: Bool
    var height: CGFloat = 112
    /// Mark beside the text instead of above it, for questions with many answers.
    var isCompact = false
    @ViewBuilder let mark: () -> Mark
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                if isCompact { mark().frame(width: 36) }
                VStack(alignment: .leading, spacing: 4) {
                    if !isCompact {
                        mark()
                        Spacer(minLength: 0)
                    }
                    Text(title)
                        .font(.system(size: 17, weight: .heavy))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(isSelected ? PaperworkStyle.limeSecondary : JourneyVisual.secondaryText)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 16, weight: .black))
                        .foregroundColor(JourneyVisual.lime)
                        .frame(width: 40, height: 40)
                        .background(Color.black, in: Circle())
                        .transition(.scale(scale: 0.2).combined(with: .opacity))
                } else {
                    Circle()
                        .strokeBorder(JourneyVisual.softBorder, lineWidth: 2)
                        .frame(width: 40, height: 40)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, isCompact ? 13 : 18)
            .foregroundColor(isSelected ? .black : JourneyVisual.primaryText)
            .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
            .background(isSelected ? JourneyVisual.lime : JourneyVisual.elevatedSurface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(isSelected ? Color.clear : JourneyVisual.softBorder, lineWidth: 1.5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, subtitle].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Small pieces

struct PaperworkCantonMenu: View {
    @ObservedObject var store: PaperworkStore
    @EnvironmentObject private var appContainer: AppContainer

    var body: some View {
        let canton = store.canton(for: appContainer.userProfile)
        Menu {
            ForEach(Canton.sortedByName, id: \.self) { item in
                Button {
                    store.choose(item, profile: appContainer.userProfile)
                } label: {
                    if item == canton {
                        Label(item.localizedName, systemImage: "checkmark")
                    } else {
                        Text(item.localizedName)
                    }
                }
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "mappin.and.ellipse")
                Text(canton.localizedName)
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
            }
            .font(.system(size: 15, weight: .bold))
            .foregroundColor(JourneyVisual.primaryText)
            .padding(.horizontal, 15)
            .frame(minHeight: 44)
            .background(JourneyVisual.softSurface, in: Capsule())
        }
        .accessibilityLabel("paperwork.canton".localized + ": " + canton.localizedName)
        .accessibilityIdentifier("paperwork.canton")
    }
}

/// An icon and a few words, for the sheets that hold the details.
struct PaperworkFact: View {
    let icon: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(.black)
                .frame(width: 34, height: 34)
                .background(JourneyVisual.lime, in: Circle())
            Text(text)
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(JourneyVisual.primaryText)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 34)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Where the numbers come from and when they were checked.
struct PaperworkSources: View {
    let urls: [URL]
    let checkedOn: String
    let note: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(unique, id: \.self) { url in
                Link(destination: url) {
                    HStack(spacing: 6) {
                        Text(verbatim: Self.host(url))
                        Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .bold))
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .frame(minHeight: 36)
                }
            }
            Text([PaperworkDate.parse(checkedOn).map { "paperwork.checked".localized(with: PaperworkDate.full($0)) }, note]
                .compactMap { $0 }
                .joined(separator: ". "))
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(JourneyVisual.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var unique: [URL] {
        var seen = Set<URL>()
        return urls.filter { seen.insert($0).inserted }
    }

    static func host(_ url: URL) -> String {
        let host = url.host() ?? url.absoluteString
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

/// Title, content and a close button for a details sheet.
struct PaperworkSheet<Content: View>: View {
    let icon: String
    let title: String
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    Image(systemName: icon)
                        .font(.system(size: 26, weight: .bold))
                        .foregroundColor(.black)
                        .frame(width: 64, height: 64)
                        .background(JourneyVisual.lime, in: Circle())
                        .accessibilityHidden(true)
                    Text(title)
                        .font(Editorial.display(30))
                        .tracking(-0.8)
                        .foregroundColor(JourneyVisual.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    content()
                }
                .padding(.horizontal, Editorial.pagePadding)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(JourneyPageBackground())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 14, weight: .bold))
                    }
                    .tint(JourneyVisual.primaryText)
                    .accessibilityLabel("common.close".localized)
                    .accessibilityIdentifier("paperwork.sheet.close")
                }
            }
        }
        .presentationDragIndicator(.visible)
    }
}

extension PaperworkDate {
    /// "березня": the month as it stands in a date, without the day.
    static func monthOnly(_ date: Date) -> String {
        dayMonth(date)
            .split(whereSeparator: \.isWhitespace)
            .first { $0.contains(where: \.isLetter) }
            .map(String.init) ?? dayMonth(date)
    }

    static func dayWord(_ days: Int) -> String {
        let form: String
        if AppLanguage.current == .uk {
            let last = days % 10, lastTwo = days % 100
            if last == 1, lastTwo != 11 { form = "one" }
            else if (2...4).contains(last), !(12...14).contains(lastTwo) { form = "few" }
            else { form = "many" }
        } else {
            form = days == 1 ? "one" : "many"
        }
        return "paperwork.days.\(form)".localized
    }
}

extension View {
    /// Page frame used by every paperwork screen.
    func paperworkPage() -> some View {
        padding(.horizontal, Editorial.pagePadding)
            .padding(.top, 8)
            .padding(.bottom, 128)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
