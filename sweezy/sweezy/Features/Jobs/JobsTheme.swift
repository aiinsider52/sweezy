import SwiftUI

// MARK: - Type

private struct JobsFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let base: CGFloat
    private let weight: Font.Weight
    private let digits: Bool

    init(size: CGFloat, weight: Font.Weight, style: Font.TextStyle, digits: Bool) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        base = size
        self.weight = weight
        self.digits = digits
    }

    func body(content: Content) -> some View {
        // Large enough to read, and long German words still fit in one line.
        let font = Font.system(size: min(size, max(base, min(base * 1.8, 42))), weight: weight)
        content.font(digits ? font.monospacedDigit() : font)
    }
}

extension View {
    /// Text on the job screens. It grows with the text size of the phone.
    func jobsFont(_ size: CGFloat, _ weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body, digits: Bool = false) -> some View {
        modifier(JobsFont(size: size, weight: weight, style: style, digits: digits))
    }

    func jobsCard(radius: CGFloat = 28, padding: CGFloat = 18) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(JourneyVisual.elevatedSurface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(JourneyVisual.softBorder, lineWidth: 1.5) }
    }

    /// Reading size for the lines that would push everything else off a small page.
    func jobsTitle(_ size: CGFloat = 30) -> some View {
        jobsFont(size, .black, relativeTo: .title)
            .tracking(-0.8)
            .foregroundColor(JourneyVisual.primaryText)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

enum JobsMotion {
    static let spring = Animation.spring(response: 0.38, dampingFraction: 0.84)
}

// MARK: - Colours of the professions

extension JobCatalog.Occupation {
    var swatch: JourneyCategorySwatch {
        switch group {
        case "clean", "doctor", "security": return JourneyCategoryPalette.teal
        case "food", "beauty", "marketing": return JourneyCategoryPalette.coral
        case "logistics", "childcare": return JourneyCategoryPalette.sand
        case "craft", "engineer", "it": return JourneyCategoryPalette.sky
        case "sales", "gardener": return JourneyCategoryPalette.lime
        default: return JourneyCategoryPalette.lilac
        }
    }
}

struct JobIcon: View {
    let occupation: JobCatalog.Occupation?
    var size: CGFloat = 46

    var body: some View {
        JourneyCategoryIcon(symbol: occupation?.icon ?? "briefcase", swatch: occupation?.swatch ?? JourneyCategoryPalette.graphite, size: size)
    }
}

// MARK: - Words

/// How the facts of a vacancy are written. One place, so the card, the page and the application say the same.
enum JobText {
    static func place(_ job: APIClient.JobItem) -> String {
        [region(job), workload(job)].compactMap { $0 }.joined(separator: " · ")
    }

    static func region(_ job: APIClient.JobItem) -> String? {
        if let location = job.location?.trimmed, !location.isEmpty { return location }
        guard let code = job.canton, let country = ResidenceCountry(rawValue: job.country ?? APIClient.countryCode) else { return nil }
        return CountryCatalog.subdivisionName(country: country, code: code)
    }

    static func workload(_ job: APIClient.JobItem) -> String? {
        guard let high = job.workload_max ?? job.workload_min else { return nil }
        let low = job.workload_min ?? high
        return low == high ? "\(high) %" : "\(low)–\(high) %"
    }

    /// "Vollzeit", "part_time" and "permanent" come from different sources and mean the same few things.
    static func employment(_ raw: String?) -> String? {
        guard let raw = raw?.trimmed, !raw.isEmpty else { return nil }
        let text = JobWords.fold(raw)
        func has(_ words: String...) -> Bool { words.contains { text.contains($0) } }
        if has("minijob", "geringfügig") { return "jobs.filter.mini".localized }
        if has("intern", "praktik") { return "jobs.employment.internship".localized }
        if has("apprent", "ausbild", "lehre", "trainee") { return "jobs.employment.apprenticeship".localized }
        let isFull = has("full", "vollzeit", "permanent"), isPart = has("part", "teilzeit")
        if isFull, isPart { return ["jobs.employment.full_time".localized, "jobs.employment.part_time".localized].joined(separator: " / ") }
        if isPart { return "jobs.employment.part_time".localized }
        if isFull { return "jobs.employment.full_time".localized }
        if has("contract", "temp", "befrist") { return "jobs.employment.contract".localized }
        return raw
    }

    static func hours(_ job: APIClient.JobItem) -> String? {
        workload(job) ?? employment(job.employment_type)
    }

    /// Nil when the vacancy names no pay. Nothing is guessed.
    static func pay(_ job: APIClient.JobItem) -> String? {
        let currency = job.salary_currency ?? (job.country == "CH" ? "CHF" : "EUR")
        func money(_ value: Int) -> String { "\(number(value, currency: currency)) \(currency)" }
        let amount: String
        switch (job.salary_min, job.salary_max) {
        case let (low?, high?) where low != high: amount = "\(number(low, currency: currency))–\(money(high))"
        case let (low?, _?): amount = money(low)
        case let (low?, nil): amount = "jobs.pay.from".localized(with: money(low))
        case let (nil, high?): amount = "jobs.pay.to".localized(with: money(high))
        case (nil, nil):
            let text = job.salary?.trimmed ?? ""
            return text.isEmpty ? nil : text
        }
        guard let period = period(job.salary_period) else { return amount }
        return "\(amount) \(period)"
    }

    static func period(_ raw: String?) -> String? {
        switch JobWords.fold(raw ?? "") {
        case "hour", "hourly", "stunde": return "jobs.pay.hour".localized
        case "month", "monthly", "monat": return "jobs.pay.month".localized
        case "year", "yearly", "annual", "jahr": return "jobs.pay.year".localized
        default: return nil
        }
    }

    /// 4'200 in Switzerland, 2.800 in the other two: the way it stands on the payslip.
    static func number(_ value: Int, currency: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = currency == "CHF" ? "'" : "."
        formatter.groupingSize = 3
        formatter.usesGroupingSeparator = true
        return formatter.string(from: value as NSNumber) ?? "\(value)"
    }

    static func german(_ job: APIClient.JobItem) -> String? {
        guard let level = job.german_level else { return nil }
        if level == "none" { return "jobs.card.german.none".localized }
        return (job.german_level_stated == true ? "jobs.card.german" : "jobs.card.german.guess").localized(with: level.uppercased())
    }

    static func posted(_ job: APIClient.JobItem, now: Date = Date()) -> String? {
        job.postedAt.map { day($0, now: now) }
    }

    static func day(_ date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ...0: return "jobs.card.today".localized
        case 1: return "jobs.card.yesterday".localized
        case ..<31: return "jobs.card.days".localized(with: days)
        default: return PaperworkDate.dayMonth(date)
        }
    }

    /// The name that has to stand next to every vacancy.
    static func source(_ job: APIClient.JobItem) -> String {
        if let name = job.attribution?.name, !name.isEmpty { return name }
        let provider = job.source.split(separator: ":").first.map(String.init) ?? ""
        return provider.isEmpty || provider == "sweezy" ? "Sweezy" : provider.prefix(1).uppercased() + provider.dropFirst()
    }

    static func fit(_ fit: JobFit?) -> String? {
        guard let fit else { return "jobs.card.compare".localized }
        guard let score = fit.score, let verdict = fit.verdict else {
            // Too little for a percentage, but the few points that can be compared are still worth a line.
            return fit.judged > 0 ? "jobs.card.fit.count".localized(with: fit.found, fit.judged) : nil
        }
        switch verdict {
        case .good: return "jobs.card.fit".localized(with: score)
        case .worthTrying: return "jobs.card.fit.try".localized(with: score)
        case .hard: return "jobs.card.fit.hard".localized(with: score)
        }
    }

    /// The text of the vacancy as paragraphs. Lines that begin with "•" belong to a list.
    struct Block: Identifiable, Equatable {
        enum Kind { case paragraph, heading, item }
        let id: Int
        let kind: Kind
        let text: String
    }

    static func blocks(_ text: String) -> [Block] {
        let lines = text.components(separatedBy: .newlines).map(\.trimmed)
        var result: [Block] = []
        for (index, line) in lines.enumerated() where !line.isEmpty {
            if let first = line.first, "•-–*·".contains(first), line.count > 2 {
                result.append(Block(id: index, kind: .item, text: String(line.dropFirst()).trimmed))
            } else {
                let next = lines.indices.contains(index + 1) ? lines[index + 1] : ""
                let isShort = line.count <= 60 && !line.hasSuffix(".") && !line.hasSuffix(",")
                let isHeading = isShort && (line.hasSuffix(":") || !next.isEmpty || lines.dropFirst(index + 1).first { !$0.isEmpty }?.first == "•") && lines.count > 2
                result.append(Block(id: index, kind: isHeading ? .heading : .paragraph, text: line))
            }
        }
        return result
    }
}

extension JobFit.Verdict {
    var title: String {
        switch self {
        case .good: return "jobs.fit.good".localized
        case .worthTrying: return "jobs.fit.try".localized
        case .hard: return "jobs.fit.hard".localized
        }
    }

    var pose: SweezyCompanionPose {
        switch self {
        case .good: return .celebrate
        case .worthTrying: return .welcome
        case .hard: return .documents
        }
    }

    /// On a white card. The word always stands next to the colour.
    var color: Color {
        switch self {
        case .good: return JourneyVisual.accentStrong
        case .worthTrying: return JourneyCategoryPalette.sand.ink
        case .hard: return JourneyVisual.secondaryText
        }
    }
}

// MARK: - Small parts

struct JobRoundButton: View {
    let icon: String
    let label: String
    var size: CGFloat = 46
    var isOn = false
    let action: () -> Void

    var body: some View {
        Button(action: action) { JobRoundLabel(icon: icon, size: size, isOn: isOn) }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.92, hapticStyle: .light))
            .accessibilityLabel(label)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct JobRoundLabel: View {
    let icon: String
    var size: CGFloat = 46
    var isOn = false

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: size * 0.37, weight: .bold))
            .contentTransition(.symbolEffect(.replace))
            .foregroundColor(isOn ? .black : JourneyVisual.primaryText)
            .frame(width: size, height: size)
            .background(isOn ? JourneyVisual.lime : JourneyVisual.softSurface, in: Circle())
            .overlay { Circle().strokeBorder(isOn ? Color.clear : JourneyVisual.softBorder, lineWidth: 1) }
            .contentShape(Circle())
    }
}

/// The black button at the bottom, with text that grows and may take two lines.
struct JobMainLabel: View {
    let title: String
    var icon = "arrow.right"
    var isWorking = false
    var isLime = false
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }
    private var ink: Color { isLime || isDark ? .black : .white }

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if isWorking {
                ProgressView().tint(ink)
            } else {
                Image(systemName: icon).foregroundColor(isLime || isDark ? .black : JourneyVisual.lime)
            }
        }
        .jobsFont(17, .heavy, relativeTo: .headline)
        .foregroundColor(ink)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 58)
        .background(isLime ? JourneyVisual.lime : isDark ? Color.white : JourneyVisual.black, in: RoundedRectangle(cornerRadius: 29, style: .continuous))
        .festiveSnow(cornerRadius: 29)
        .contentShape(RoundedRectangle(cornerRadius: 29, style: .continuous))
    }
}

/// A short remark that belongs to the page, such as what is still missing.
struct JobNote: View {
    let icon: String
    let text: String
    var isWarning = false

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: icon).jobsFont(17, .bold).foregroundColor(isWarning ? JourneyVisual.coral : JourneyVisual.accentStrong)
            Text(text).jobsFont(16, .semibold).foregroundColor(JourneyVisual.primaryText).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(15)
        .background((isWarning ? JourneyVisual.coral : JourneyVisual.lime).opacity(0.14), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// The same size with an outline, for the second choice.
struct JobSecondLabel: View {
    let title: String
    var icon: String?

    var body: some View {
        HStack(spacing: 9) {
            if let icon { Image(systemName: icon).jobsFont(15, .bold) }
            Text(title).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .jobsFont(16, .heavy, relativeTo: .headline)
        .foregroundColor(JourneyVisual.primaryText)
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: 52)
        .background(JourneyVisual.elevatedSurface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(JourneyVisual.softBorder, lineWidth: 1.5) }
        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}

/// A small fact on a card.
struct JobTag: View {
    let text: String
    var icon: String?
    var isLime = false

    var body: some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon).jobsFont(12, .black, relativeTo: .footnote) }
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .jobsFont(14, .bold, relativeTo: .footnote)
        .foregroundColor(isLime ? .black : JourneyVisual.primaryText)
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .frame(minHeight: 30)
        .background(isLime ? JourneyVisual.lime : JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    }
}

/// How much of the CV fits, as a ring. The number stands next to it in words.
struct JobRing: View {
    let score: Int?
    var color: Color = JourneyVisual.accentStrong
    var track: Color = JourneyVisual.softBorder
    var size: CGFloat = 26
    var lineWidth: CGFloat = 5

    var body: some View {
        ZStack {
            Circle().stroke(track, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: CGFloat(score ?? 0) / 100)
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(lineWidth / 2)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// "Added to your CV · Undo" above the bottom of the page.
private struct JobNoticeBar: ViewModifier {
    @ObservedObject var store: JobsStore
    let isShown: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if isShown, let notice = store.notice {
                HStack(spacing: 14) {
                    Text(notice.text)
                        .jobsFont(15, .bold, relativeTo: .subheadline)
                        .foregroundColor(.white)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if let undo = notice.undo {
                        Button {
                            undo()
                            withAnimation(JobsMotion.spring) { store.notice = nil }
                        } label: {
                            Text("jobs.fit.undo".localized).jobsFont(15, .heavy, relativeTo: .subheadline).foregroundColor(JourneyVisual.lime).frame(minHeight: 44)
                        }
                        .accessibilityIdentifier("jobs.notice.undo")
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 6)
                .frame(minHeight: 54)
                .background(PaperworkStyle.ink, in: RoundedRectangle(cornerRadius: 27, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 27, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 1) }
                .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                .task(id: notice.id) {
                    UIAccessibility.post(notification: .announcement, argument: notice.text)
                    try? await Task.sleep(for: .seconds(5))
                    guard !Task.isCancelled, store.notice?.id == notice.id else { return }
                    withAnimation(JobsMotion.spring) { store.notice = nil }
                }
            }
        }
        .animation(JobsMotion.spring, value: store.notice?.id)
    }
}

extension View {
    /// Only the screen in front shows the notice.
    func jobNotices(_ store: JobsStore, isShown: Bool = true) -> some View {
        modifier(JobNoticeBar(store: store, isShown: isShown))
    }
}

/// The name of the source. The badge follows the rules of Adzuna: its word, a link, at least 116 x 23 points.
struct JobSourceLabel: View {
    let job: APIClient.JobItem
    @Environment(\.openURL) private var openURL

    var body: some View {
        let name = JobText.source(job)
        if job.attribution?.style == "badge", let link = job.attribution.flatMap({ URL.webPage($0.url) }) {
            Button { openURL(link) } label: {
                HStack(spacing: 5) {
                    Text(verbatim: name).jobsFont(17, .heavy, relativeTo: .footnote)
                    Image(systemName: "arrow.up.right").jobsFont(11, .black, relativeTo: .footnote)
                }
                .foregroundColor(JourneyVisual.primaryText)
                .frame(minWidth: 116, minHeight: 44, alignment: .trailing)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("jobs.detail.source".localized(with: name))
        } else {
            Text(verbatim: name)
                .jobsFont(13, .semibold, relativeTo: .footnote)
                .foregroundColor(JourneyVisual.secondaryText)
        }
    }
}
