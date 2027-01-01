import CoreLocation
import MapKit
import SwiftUI

/// What a card in a conversation can ask for.
enum ChatCardAction {
    case agree(Date)
    case otherTime
    case calendar(Date)
    case route(String)
    case call(String)
}

@MainActor
enum ChatCardLink {
    static func route(to address: String) {
        var link = URLComponents(string: "https://maps.apple.com/")
        link?.queryItems = [URLQueryItem(name: "daddr", value: address)]
        if let url = link?.url { UIApplication.shared.open(url) }
    }

    static func call(_ number: String) {
        if let url = URL(string: "tel:\(number.filter { $0.isASCIIDigit || $0 == "+" })") { UIApplication.shared.open(url) }
    }
}

struct ChatDayLabel: View {
    let date: Date

    var body: some View {
        Text(ChatText.day(date))
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(JourneyVisual.secondaryText)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(JourneyVisual.softSurface, in: Capsule())
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .accessibilityAddTraits(.isHeader)
    }
}

struct ChatBubble: View {
    let bubble: ChatThreadItem.Bubble
    var offersOtherTime = true
    let retry: () -> Void
    let act: (ChatCardAction) -> Void

    private var message: ChatMessage { bubble.message }
    private var isMine: Bool { bubble.isMine }

    var body: some View {
        VStack(alignment: isMine ? .trailing : .leading, spacing: 6) {
            content
            if message.deliveryState == .failed {
                if message.media == nil {
                    Button(action: retry) { ChatFailedLabel(text: "chat.failed".localized, icon: "arrow.clockwise") }.buttonStyle(.plain)
                } else {
                    ChatMediaFailure(message: message, retry: retry)
                }
            } else if message.deliveryState == .waiting, bubble.endsGroup {
                // Once below several texts. The bubble says the same to VoiceOver.
                Label("chat.media.waiting".localized, systemImage: "wifi.slash")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(JourneyVisual.secondaryText)
                    .accessibilityHidden(true)
            }
            if bubble.isRisky { ChatRiskNote() }
        }
        .chatRow(isMine: isMine, startsGroup: bubble.startsGroup)
    }

    @ViewBuilder
    private var content: some View {
        if let media = message.media {
            if media.removed {
                ChatRemovedLine(bubble: bubble, media: media)
            } else if media.kind == .photo {
                ChatPhotoBubble(bubbles: [bubble])
            } else {
                ChatVoiceContent(message: message, isMine: isMine)
                    .padding(.leading, 9)
                    .padding(.trailing, 12)
                    .padding(.top, 9)
                    .padding(.bottom, 5)
                    .frame(width: ChatPhotoSize.width)
                    .overlay(alignment: .bottomTrailing) {
                        ChatStamp(message: message, isMine: isMine)
                            .foregroundStyle(isMine ? BusinessInk.ink.opacity(0.62) : JourneyVisual.secondaryText)
                            .padding(.trailing, 13)
                            .padding(.bottom, 9)
                    }
                    .background(isMine ? JourneyVisual.lime : JourneyVisual.softSurface, in: bubble.shape)
                    .contentShape(bubble.shape)
                    .modifier(ChatMediaMenu(message: message))
            }
        } else {
            words
        }
    }

    @ViewBuilder
    private var words: some View {
        switch bubble.card {
        case .time(let date):
            ChatMeetingTicket(date: date, isMine: isMine, isAgreed: bubble.isAgreed, offersOtherTime: offersOtherTime, act: act)
        case .agreed(let date):
            text("👍 \("chat.meeting.yes".localized(with: ChatText.meeting(date)))")
        case .place(let address):
            ChatPlaceCard(address: address, isMine: isMine) { act(.route(address)) }
        case .phone(let number):
            ChatPhoneCard(number: number, isMine: isMine) { act(.call(number)) }
        case nil:
            if ChatText.isOnlyEmoji(message.body) {
                Text(message.body.trimmed)
                    .font(.system(size: 46))
                    .overlay(alignment: .bottomTrailing) { ChatStamp(message: message, isMine: isMine).foregroundStyle(JourneyVisual.secondaryText).offset(y: 14) }
                    .padding(.bottom, 14)
                    .accessibilityElement(children: .combine)
            } else {
                text(message.body)
            }
        }
    }

    private func text(_ body: String) -> some View {
        ChatWords(message: message, isMine: isMine, text: body)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(isMine ? JourneyVisual.lime : JourneyVisual.softSurface, in: bubble.shape)
            .opacity(message.deliveryState == .sending || message.deliveryState == .waiting ? 0.72 : 1)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityLabel(body)
            .accessibilityValue(ChatStamp.spoken(message, isMine: isMine))
    }
}

/// Several photos sent together, in one bubble.
struct ChatPhotosBubble: View {
    let bubbles: [ChatThreadItem.Bubble]

    var body: some View {
        if let first = bubbles.first {
            VStack(alignment: first.isMine ? .trailing : .leading, spacing: 6) {
                ChatPhotoBubble(bubbles: bubbles)
                if bubbles.contains(where: \.isRisky) { ChatRiskNote() }
            }
            .chatRow(isMine: first.isMine, startsGroup: first.startsGroup)
        }
    }
}

/// One photo or a grid, with the words of the last one below and the time in the corner.
private struct ChatPhotoBubble: View {
    let bubbles: [ChatThreadItem.Bubble]

    var body: some View {
        if let first = bubbles.first, let last = bubbles.last {
            let message = last.message, words = message.words
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    if bubbles.count == 1 {
                        ChatPhotoTile(message: message, size: CGSize(width: ChatPhotoSize.width, height: ChatPhotoSize.height(message.media)))
                            .modifier(ChatMediaMenu(message: message))
                    } else {
                        ChatPhotoGrid(bubbles: bubbles)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if words.isEmpty {
                        ChatStamp(message: message, isMine: last.isMine, readColor: JourneyVisual.lime)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .frame(height: 22)
                            .background(.black.opacity(0.52), in: Capsule())
                            .padding(7)
                            .allowsHitTesting(false)
                    }
                }
                if !words.isEmpty {
                    ChatWords(message: message, isMine: last.isMine, text: words)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 9)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: ChatPhotoSize.width)
            .background(last.isMine ? JourneyVisual.lime : JourneyVisual.softSurface)
            .clipShape(first.shape)
        }
    }
}

/// Words with the time at the end of the last line.
private struct ChatWords: View {
    let message: ChatMessage
    let isMine: Bool
    let text: String

    var body: some View {
        var words = ChatText.linked(text)
        // Room for the time at the end of the last line; it moves to a line of its own when there is none.
        var room = AttributedString(" \(String(repeating: "\u{00A0}", count: isMine ? 10 : 3))\(ChatText.stamp(message.createdAt))")
        room.font = .system(size: 12, weight: .semibold)
        room.foregroundColor = .clear
        words.append(room)
        return Text(words)
            .font(.system(size: 17))
            .foregroundStyle(isMine ? BusinessInk.ink : JourneyVisual.primaryText)
            .tint(isMine ? BusinessInk.ink : JourneyVisual.accentText)
            .fixedSize(horizontal: false, vertical: true)
            .overlay(alignment: .bottomTrailing) {
                ChatStamp(message: message, isMine: isMine).foregroundStyle(isMine ? BusinessInk.ink.opacity(0.62) : JourneyVisual.secondaryText)
            }
    }
}

/// "Photo deleted", where the photo was.
private struct ChatRemovedLine: View {
    let bubble: ChatThreadItem.Bubble
    let media: ChatMedia

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "trash").font(.system(size: 13, weight: .semibold))
            Text(media.label).font(.system(size: 15, weight: .medium))
            ChatStamp(message: bubble.message, isMine: bubble.isMine, readColor: JourneyVisual.secondaryText).padding(.leading, 4)
        }
        .foregroundStyle(JourneyVisual.secondaryText)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .overlay(bubble.shape.stroke(JourneyVisual.softBorder, lineWidth: 1))
        .contentShape(bubble.shape)
        .modifier(ChatMediaMenu(message: bubble.message))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(media.label)
        .accessibilityValue(ChatStamp.spoken(bubble.message, isMine: bubble.isMine))
        .accessibilityIdentifier("chat.removed")
    }
}

/// Why a photo or voice message was not sent, and what can be done about it.
private struct ChatMediaFailure: View {
    let message: ChatMessage
    let retry: () -> Void
    @Environment(ChatMediaDesk.self) private var desk

    var body: some View {
        let item = desk.store.outbox.item(message.clientMessageID)
        let canRetry = item?.canRetry ?? false
        VStack(alignment: .trailing, spacing: 0) {
            if let text = item?.failureText {
                Text(text)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(JourneyVisual.coral)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: ChatPhotoSize.width, alignment: .trailing)
            }
            HStack(spacing: 18) {
                Button { desk.remove(message) } label: { ChatFailedLabel(text: "common.delete".localized, icon: "trash") }
                    .accessibilityIdentifier("chat.media.failed.delete")
                if canRetry {
                    Button(action: retry) { ChatFailedLabel(text: (item?.failureText == nil ? "chat.failed" : "common.retry").localized, icon: "arrow.clockwise") }
                        .accessibilityIdentifier("chat.media.failed.retry")
                }
            }
            .buttonStyle(.plain)
        }
    }
}

private struct ChatFailedLabel: View {
    let text: String
    let icon: String

    var body: some View {
        Label(text, systemImage: icon)
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(JourneyVisual.coral)
            .frame(minHeight: 36)
            .contentShape(Rectangle())
    }
}

/// The time of a message and how far it has come.
struct ChatStamp: View {
    let message: ChatMessage
    let isMine: Bool
    var readColor = BusinessInk.ink

    var body: some View {
        HStack(spacing: 3) {
            Text(ChatText.stamp(message.createdAt)).monospacedDigit()
            if isMine {
                switch message.deliveryState {
                case .sending, .waiting: Image(systemName: "clock").font(.system(size: 10, weight: .bold))
                case .sent: ChatTicks(count: 1)
                case .delivered: ChatTicks(count: 2)
                case .read: ChatTicks(count: 2).foregroundStyle(readColor)
                case .failed: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(JourneyVisual.coral)
                }
            }
        }
        .font(.system(size: 12, weight: .semibold))
        .lineLimit(1)
        .fixedSize()
        .accessibilityHidden(true)
    }

    static func spoken(_ message: ChatMessage, isMine: Bool) -> String {
        "\(isMine ? "chat.you".localized : ""), \(ChatText.stamp(message.createdAt)) \(isMine ? state(message) : "")"
    }

    private static func state(_ message: ChatMessage) -> String {
        switch message.deliveryState {
        case .sending: "chat.state.sending".localized
        case .waiting: "chat.media.waiting".localized
        case .sent: "chat.state.sent".localized
        case .delivered: "chat.state.delivered".localized
        case .read: "chat.state.read".localized
        case .failed: "chat.failed".localized
        }
    }
}

extension ChatThreadItem.Bubble {
    var shape: UnevenRoundedRectangle {
        let near: CGFloat = 7, far: CGFloat = 20
        let top = startsGroup ? far : near
        return isMine
            ? UnevenRoundedRectangle(topLeadingRadius: far, bottomLeadingRadius: far, bottomTrailingRadius: near, topTrailingRadius: top, style: .continuous)
            : UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: near, bottomTrailingRadius: far, topTrailingRadius: far, style: .continuous)
    }
}

private extension View {
    func chatRow(isMine: Bool, startsGroup: Bool) -> some View {
        padding(isMine ? .leading : .trailing, 52)
            .frame(maxWidth: .infinity, alignment: isMine ? .trailing : .leading)
            .padding(.top, startsGroup ? 10 : 3)
    }
}

/// One tick for sent, two for delivered.
private struct ChatTicks: View {
    let count: Int
    var body: some View {
        ZStack(alignment: .leading) {
            ForEach(0..<count, id: \.self) { index in
                Image(systemName: "checkmark").font(.system(size: 9.5, weight: .heavy)).offset(x: CGFloat(index) * 5)
            }
        }
        .frame(width: count == 2 ? 16 : 11, alignment: .leading)
    }
}

private struct ChatRiskNote: View {
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.shield.fill").font(.system(size: 16, weight: .bold)).foregroundStyle(JourneyVisual.coral)
            Text("chat.safety.risky".localized)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(JourneyVisual.primaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(JourneyVisual.coral.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("chat.risk")
    }
}

// MARK: - Cards

/// A proposed time as a ticket. Once the other side has said yes it turns lime and gets its stamp.
struct ChatMeetingTicket: View {
    let date: Date
    let isMine: Bool
    let isAgreed: Bool
    var offersOtherTime = true
    let act: (ChatCardAction) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isStamped = false

    private var isPast: Bool { date < Date() }
    private var ink: Color { isAgreed ? BusinessInk.ink : JourneyVisual.primaryText }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .lastTextBaseline, spacing: 12) {
                Text(ChatText.meetingDay(date)).font(.system(size: 62, weight: .black)).tracking(-3.5)
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(ChatText.meetingMonth(date)), \(ChatText.meetingWeekday(date))").font(.system(size: 14, weight: .bold))
                    Text(ChatText.meetingTime(date)).font(.system(size: 27, weight: .black)).tracking(-0.8).monospacedDigit()
                }
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            }
            .frame(height: 62)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\((isAgreed ? "chat.meeting.agreed" : "chat.meeting.proposed").localized), \(ChatText.meeting(date))")
            tear
            actions
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 14)
        .frame(width: 272, alignment: .leading)
        .background(isAgreed ? JourneyVisual.lime : JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .festiveSnow(cornerRadius: 24, when: isAgreed)
        .overlay(alignment: .topTrailing) {
            if isAgreed {
                Text("chat.meeting.agreed".localized)
                    .font(.system(size: 13, weight: .black))
                    .textCase(.uppercase)
                    .foregroundStyle(BusinessInk.ink)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(BusinessInk.ink, lineWidth: 2.5))
                    .rotationEffect(.degrees(isStamped ? -8 : 12))
                    .scaleEffect(isStamped ? 1 : 2.4)
                    .opacity(isStamped ? 1 : 0)
                    .offset(x: 8, y: 62)
                    .accessibilityHidden(true)
            }
        }
        .onAppear { isStamped = isAgreed }
        .onChange(of: isAgreed) { _, agreed in
            guard agreed, !reduceMotion else {
                isStamped = agreed
                return
            }
            withAnimation(.timingCurve(0.5, 0, 0.8, 0.4, duration: 0.28).delay(0.25)) { isStamped = true }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: isAgreed)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chat.ticket")
    }

    private var tear: some View {
        ZStack {
            Rectangle().fill(.clear).frame(height: 2).overlay {
                GeometryReader { line in
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: 1))
                        path.addLine(to: CGPoint(x: line.size.width, y: 1))
                    }
                    .stroke(ink.opacity(0.28), style: StrokeStyle(lineWidth: 2, dash: [6, 6]))
                }
            }
            .padding(.horizontal, 12)
            HStack {
                Circle().fill(JourneyVisual.pageBackground).frame(width: 18, height: 18).offset(x: -9)
                Spacer()
                Circle().fill(JourneyVisual.pageBackground).frame(width: 18, height: 18).offset(x: 9)
            }
        }
        .padding(.horizontal, -16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var actions: some View {
        if isPast {
            note("chat.meeting.past".localized)
        } else if isAgreed {
            cardButton("chat.meeting.calendar".localized, icon: "calendar.badge.plus", isStrong: false) { act(.calendar(date)) }
        } else if isMine {
            note("chat.meeting.waiting".localized)
        } else {
            HStack(spacing: 8) {
                cardButton("chat.meeting.agree".localized, icon: nil, isStrong: true) { act(.agree(date)) }
                    .accessibilityIdentifier("chat.meeting.agree")
                if offersOtherTime { cardButton("chat.meeting.other".localized, icon: nil, isStrong: false) { act(.otherTime) } }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 15)).foregroundStyle(isAgreed ? BusinessInk.ink.opacity(0.7) : JourneyVisual.secondaryText).frame(minHeight: 24)
    }

    private func cardButton(_ title: String, icon: String?, isStrong: Bool, action: @escaping () -> Void) -> some View {
        ChatCardButton(title: title, icon: icon, isStrong: isStrong, ink: ink, action: action)
    }
}

private struct ChatCardButton: View {
    let title: String
    let icon: String?
    let isStrong: Bool
    var ink = JourneyVisual.primaryText
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let icon { Image(systemName: icon).font(.system(size: 14, weight: .bold)) }
                Text(title).font(.system(size: 15, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(isStrong ? BusinessInk.ink : ink)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background { if isStrong { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(JourneyVisual.lime) } }
            .overlay { if !isStrong { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ink.opacity(0.22), lineWidth: 1.5) } }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.95, hapticStyle: .light))
    }
}

/// An address with a piece of the map around it.
private struct ChatPlaceCard: View {
    let address: String
    let isMine: Bool
    let route: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ChatMapPicture(address: address).frame(height: 116)
            VStack(alignment: .leading, spacing: 12) {
                Text(address)
                    .font(.system(size: 17, weight: .heavy))
                    .foregroundStyle(JourneyVisual.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                ChatCardButton(title: "chat.place.route".localized, icon: "arrow.triangle.turn.up.right.diamond.fill", isStrong: !isMine, action: route)
            }
            .padding(14)
        }
        .frame(width: 272, alignment: .leading)
        .background(JourneyVisual.softSurface)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chat.place")
    }
}

private struct ChatMapPicture: View {
    let address: String
    @Environment(\.colorScheme) private var colorScheme
    @State private var picture: UIImage?

    private static let cache = NSCache<NSString, UIImage>()

    var body: some View {
        ZStack {
            JourneyVisual.softSurface
            if let picture { Image(uiImage: picture).resizable().scaledToFill().transition(.opacity) }
            Image(systemName: "mappin.circle.fill")
                .font(.system(size: 36, weight: .bold))
                .symbolRenderingMode(.palette)
                .foregroundStyle(BusinessInk.ink, JourneyVisual.lime)
                .background(Circle().fill(BusinessInk.ink).padding(-3))
        }
        .frame(maxWidth: .infinity)
        .cropped()
        .accessibilityHidden(true)
        .task(id: colorScheme) {
            let key = "\(address)-\(colorScheme)" as NSString
            if let known = Self.cache.object(forKey: key) {
                picture = known
                return
            }
            guard let spot = try? await CLGeocoder().geocodeAddressString(address).first?.location?.coordinate else { return }
            let options = MKMapSnapshotter.Options()
            options.region = MKCoordinateRegion(center: spot, latitudinalMeters: 300, longitudinalMeters: 700)
            options.size = CGSize(width: 272, height: 116)
            options.traitCollection = UITraitCollection(userInterfaceStyle: colorScheme == .dark ? .dark : .light)
            options.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
            guard let shot = try? await MKMapSnapshotter(options: options).start(), !Task.isCancelled else { return }
            Self.cache.setObject(shot.image, forKey: key)
            withAnimation(.easeOut(duration: 0.2)) { picture = shot.image }
        }
    }
}

private struct ChatPhoneCard: View {
    let number: String
    let isMine: Bool
    let call: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "phone.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(BusinessInk.ink)
                    .frame(width: 44, height: 44)
                    .background(JourneyVisual.lime, in: Circle())
                    .accessibilityHidden(true)
                Text(number)
                    .font(.system(size: 19, weight: .black))
                    .monospacedDigit()
                    .foregroundStyle(JourneyVisual.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            if !isMine { ChatCardButton(title: "chat.phone.call".localized, icon: nil, isStrong: true, action: call) }
        }
        .padding(14)
        .frame(width: 272, alignment: .leading)
        .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chat.phone")
    }
}
