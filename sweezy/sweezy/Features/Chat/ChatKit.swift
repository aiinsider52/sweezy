import SwiftUI

/// Dates and words of the chat.
enum ChatText {
    /// Meetings are shown in the time zone they happen in, stamps in the one of the phone.
    private static func format(_ date: Date, _ template: String, zone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = AppLanguage.current.locale
        formatter.timeZone = zone
        formatter.dateFormat = template
        return formatter.string(from: date)
    }

    static func stamp(_ date: Date) -> String { format(date, "HH:mm") }

    /// "Сьогодні", "Вчора", "22 грудня", and the year once it is another one.
    static func day(_ date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return "chat.day.today".localized }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "chat.day.yesterday".localized }
        let isThisYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        let dot = AppLanguage.current == .de ? "." : ""
        return format(date, "d\(dot) MMMM\(isThisYear ? "" : " yyyy")")
    }

    /// In the list: the time today, then the weekday, then the date.
    static func listTime(_ date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return stamp(date) }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "chat.day.yesterday".localized }
        if now.timeIntervalSince(date) < 6 * 86_400 { return format(date, "EEEEEE") }
        return format(date, "dd.MM.yy")
    }

    static func meetingDay(_ date: Date) -> String { format(date, "d", zone: ChatCard.timeZone) }
    static func meetingMonth(_ date: Date) -> String { format(date, "MMMM", zone: ChatCard.timeZone) }
    static func meetingWeekday(_ date: Date) -> String { format(date, "EEEE", zone: ChatCard.timeZone) }
    static func meetingShortWeekday(_ date: Date) -> String { format(date, "EEEEEE", zone: ChatCard.timeZone) }
    static func meetingTime(_ date: Date) -> String { format(date, "HH:mm", zone: ChatCard.timeZone) }
    /// "сб, 27 грудня, 14:00"
    static func meeting(_ date: Date) -> String {
        let dot = AppLanguage.current == .de ? "." : ""
        return "\(meetingShortWeekday(date)), \(format(date, "d\(dot) MMMM, HH:mm", zone: ChatCard.timeZone))"
    }

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType([.link, .phoneNumber]).rawValue)
    private static let cache = NSCache<NSString, NSAttributedString>()

    /// The words with links and phone numbers that can be tapped.
    static func linked(_ body: String) -> AttributedString {
        if let known = cache.object(forKey: body as NSString) { return AttributedString(known) }
        let text = NSMutableAttributedString(string: body)
        for match in detector?.matches(in: body, range: NSRange(location: 0, length: text.length)) ?? [] {
            let url = match.url ?? match.phoneNumber.flatMap { URL(string: "tel:\($0.filter { $0.isASCIIDigit || $0 == "+" })") }
            guard let url else { continue }
            text.addAttributes([.link: url, .underlineStyle: NSUnderlineStyle.single.rawValue], range: match.range)
        }
        cache.setObject(text, forKey: body as NSString)
        return AttributedString(text)
    }

    /// One to three emoji and nothing else are shown large.
    static func isOnlyEmoji(_ body: String) -> Bool {
        let text = body.trimmed
        return (1...3).contains(text.count) && text.allSatisfy { character in
            guard let first = character.unicodeScalars.first else { return false }
            return first.properties.isEmojiPresentation || (first.properties.isEmoji && character.unicodeScalars.count > 1 && !character.isASCIIDigit)
        }
    }
}

/// A speech bubble whose tail points down to the left.
struct ChatBubbleShape: Shape {
    func path(in rect: CGRect) -> Path {
        let body = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height * 0.86)
        var path = Path(roundedRect: body, cornerRadius: body.height * 0.44, style: .continuous)
        var tail = Path()
        tail.move(to: CGPoint(x: rect.minX + rect.width * 0.20, y: body.maxY - body.height * 0.18))
        tail.addQuadCurve(
            to: CGPoint(x: rect.minX + rect.width * 0.12, y: rect.maxY),
            control: CGPoint(x: rect.minX + rect.width * 0.21, y: rect.minY + rect.height * 0.92)
        )
        tail.addQuadCurve(
            to: CGPoint(x: rect.minX + rect.width * 0.48, y: body.maxY - 0.5),
            control: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.maxY)
        )
        tail.closeSubpath()
        path = path.union(tail)
        return path
    }
}

/// The sign of the chats: a bubble with a face. When something new has come it turns lime and says how much.
struct ChatMark: View {
    var unread = 0
    var size: CGFloat = 44
    var isWearingSnow = true

    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isBlinking = false

    private var hasNews: Bool { unread > 0 }

    var body: some View {
        ChatBubbleShape()
            .fill(hasNews ? JourneyVisual.lime : JourneyVisual.primaryText)
            .overlay {
                Group {
                    if hasNews {
                        Text(unread > 99 ? "99" : "\(unread)")
                            .font(.system(size: size * (unread > 9 ? 0.38 : 0.46), weight: .black))
                            .monospacedDigit()
                            .foregroundStyle(BusinessInk.ink)
                            .contentTransition(.numericText())
                    } else {
                        face
                    }
                }
                .padding(.bottom, size * 0.13)
            }
            .overlay(alignment: .top) {
                if isWearingSnow && festiveDecor && FestiveSeason.isSeasonNow {
                    FestiveSnowCap().frame(width: size * 0.74, height: size * 0.19).offset(y: -size * 0.075)
                }
            }
            .frame(width: size, height: size * 0.94)
            .keyframeAnimator(initialValue: 0.0, trigger: unread) { view, angle in
                view.rotationEffect(.degrees(reduceMotion ? 0 : angle), anchor: .bottomLeading)
            } keyframes: { _ in
                KeyframeTrack {
                    SpringKeyframe(-12, duration: 0.14)
                    SpringKeyframe(9, duration: 0.16)
                    SpringKeyframe(0, duration: 0.4, spring: .bouncy)
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.7), value: hasNews)
            .task(id: hasNews) {
                guard !hasNews, !reduceMotion else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(4.2))
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeIn(duration: 0.07)) { isBlinking = true }
                    try? await Task.sleep(for: .milliseconds(110))
                    withAnimation(.easeOut(duration: 0.1)) { isBlinking = false }
                }
            }
            .accessibilityHidden(true)
    }

    private var face: some View {
        VStack(spacing: size * 0.055) {
            HStack(spacing: size * 0.2) {
                ForEach(0..<2, id: \.self) { _ in
                    Capsule().frame(width: size * 0.105, height: size * 0.155).scaleEffect(y: isBlinking ? 0.15 : 1)
                }
            }
            Smile().stroke(style: StrokeStyle(lineWidth: size * 0.07, lineCap: .round)).frame(width: size * 0.3, height: size * 0.1)
        }
        .foregroundStyle(ChatInk.onPrimary)
    }

    private struct Smile: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.minX, y: rect.minY))
                path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.midX, y: rect.maxY * 2))
            }
        }
    }
}

enum ChatInk {
    /// The accent on the page's own black: lime on black, black on the white of the dark look.
    static let onPrimary = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 0.067, green: 0.067, blue: 0.063, alpha: 1) : UIColor(red: 0.78, green: 1, blue: 0.02, alpha: 1)
    })
}

/// The first letters of a name on a colour that stays with the person.
struct ChatAvatar: View {
    let name: String
    let id: String
    var size: CGFloat = 54

    var body: some View {
        let swatch = JourneyCategoryPalette.swatch(for: id)
        Text(Self.letters(name))
            .font(.system(size: size * 0.38, weight: .black))
            .foregroundStyle(swatch.ink)
            .frame(width: size, height: size)
            .background(swatch.fill, in: Circle())
            .accessibilityHidden(true)
    }

    static func letters(_ name: String) -> String {
        let letters = name.split(separator: " ").prefix(2).compactMap(\.first)
        return letters.isEmpty ? "S" : String(letters).uppercased()
    }
}

/// The picture of the listing a conversation is about.
struct ChatListingPicture: View {
    let conversation: ChatConversation
    var size: CGFloat = 48
    var radius: CGFloat = 14

    var body: some View {
        Group {
            if let raw = conversation.listingImageURL, let url = APIClient.resolveMediaURL(raw) {
                CachedAsyncImage(url: url, size: .thumbnail) { sign }
            } else {
                sign
            }
        }
        .frame(width: size, height: size)
        .cropped(to: RoundedRectangle(cornerRadius: radius, style: .continuous))
        .accessibilityHidden(true)
    }

    private var sign: some View {
        let swatch = conversation.listingType == "item" ? JourneyCategoryPalette.sand : JourneyCategoryPalette.sky
        return ZStack {
            swatch.fill
            Image(systemName: symbol).font(.system(size: size * 0.38, weight: .bold)).foregroundStyle(swatch.ink)
        }
    }

    private var symbol: String {
        switch conversation.listingType {
        case "item": "shippingbox.fill"
        case "job": "briefcase.fill"
        case "service": "wrench.and.screwdriver.fill"
        default: "person.2.fill"
        }
    }
}

/// Three dots that hop while the other side is typing.
struct ChatTypingDots: View {
    var color = JourneyVisual.secondaryText
    var size: CGFloat = 8
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: size * 0.6) {
            ForEach(0..<3, id: \.self) { index in
                let dot = Circle().fill(color).frame(width: size, height: size)
                if reduceMotion {
                    dot
                } else {
                    dot.phaseAnimator([0, 1]) { view, phase in
                        view.offset(y: phase == 1 ? -size * 0.5 : 0).opacity(phase == 1 ? 1 : 0.45)
                    } animation: { _ in .easeInOut(duration: 0.45).delay(Double(index) * 0.15) }
                }
            }
        }
        .accessibilityLabel("chat.status.typing".localized)
    }
}

/// A round button in the head of a chat page.
struct ChatRoundIcon: View {
    let icon: String
    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 17, weight: .bold))
            .foregroundStyle(JourneyVisual.primaryText)
            .frame(width: 44, height: 44)
            .background(JourneyVisual.softSurface, in: Circle())
            .contentShape(Circle())
    }
}
