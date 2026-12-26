import SensitiveContentAnalysis
import SwiftUI

/// Apple's check for nudity and violence. It runs on this phone and only if the person, or a parent, has switched it on.
/// What it finds stays here: no log, no report, no word to our server. Apple forbids that as well.
@MainActor
protocol PhotoChecker {
    var strictness: ChatPhotoGuard.Strictness { get }
    func isSensitive(_ image: CGImage) async -> Bool
}

@MainActor
@Observable
final class ChatPhotoGuard {
    enum Strictness {
        /// Not switched on.
        case off
        /// "Sensitive Content Warning" of an adult: a cover with one button.
        case simple
        /// "Communication Safety" of a child: a full screen with two steps, before looking and before sending.
        case descriptive
    }

    static let shared = ChatPhotoGuard()

    /// In memory only.
    private(set) var flagged: Set<String> = []
    private var allowed: Set<String> = []
    @ObservationIgnored private var checked: Set<String> = []
    @ObservationIgnored private let checker: PhotoChecker

    init(checker: PhotoChecker? = nil) { self.checker = checker ?? AppleChecker() }

    var strictness: Strictness { checker.strictness }

    /// Received photos, before anybody sees them.
    func check(_ image: UIImage, of messageID: String) async {
        guard !checked.contains(messageID), strictness != .off, let picture = image.cgImage else { return }
        let isSensitive = await checker.isSensitive(picture)
        checked.insert(messageID)
        if isSensitive { flagged.insert(messageID) }
    }

    /// Own photos are looked at only for children.
    func refusesToSend(_ image: UIImage) async -> Bool {
        guard strictness == .descriptive, let picture = image.cgImage else { return false }
        return await checker.isSensitive(picture)
    }

    func hides(_ messageID: String) -> Bool { flagged.contains(messageID) && !allowed.contains(messageID) }
    func allow(_ messageID: String) { allowed.insert(messageID) }
}

@MainActor
struct AppleChecker: PhotoChecker {
    private let analyzer = SCSensitivityAnalyzer()

    var strictness: ChatPhotoGuard.Strictness {
        switch analyzer.analysisPolicy {
        case .disabled: .off
        case .simpleInterventions: .simple
        case .descriptiveInterventions: .descriptive
        @unknown default: .descriptive
        }
    }

    func isSensitive(_ image: CGImage) async -> Bool {
        // If the check itself fails, the picture is treated as an ordinary one: the cover of the chat is still there.
        (try? await analyzer.analyzeImage(image).isSensitive) ?? false
    }
}

/// Two steps in simple words, for a photo a child has received or wants to send.
struct ChatGuardView: View {
    enum Purpose { case received, own }

    let purpose: Purpose
    /// Only for a received photo. An own one is not sent.
    var show: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var step = 0
    @State private var isHelpOpen = false

    private var title: String {
        switch (purpose, step) {
        case (.received, 0): "chat.guard.received.title"
        case (.received, _): "chat.guard.received.sure"
        case (.own, 0): "chat.photo.refused.title"
        case (.own, _): "chat.guard.own.advice.title"
        }
    }

    private var words: String {
        switch (purpose, step) {
        case (.received, 0): "chat.guard.received.body"
        case (.received, _): "chat.guard.received.advice"
        case (.own, 0): "chat.photo.refused.body"
        case (.own, _): "chat.guard.own.advice"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 18) {
                    // Words and phone numbers need the room more than the picture does.
                    if !isHelpOpen, !textSize.isAccessibilitySize {
                        SweezyCompanionPicture(pose: .help)
                            .frame(height: 190)
                            .accessibilityHidden(true)
                    }
                    Text(title.localized)
                        .font(.title.weight(.black))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("chat.guard.title")
                    // The numbers take the place of the sentence, so all of them are in sight on a small phone too.
                    if isHelpOpen {
                        help
                    } else {
                        Text(words.localized)
                            .font(.title3)
                            .foregroundStyle(JourneyVisual.secondaryText)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .foregroundStyle(JourneyVisual.primaryText)
                .padding(.horizontal, 26)
                .padding(.top, 34)
                .padding(.bottom, 20)
                .frame(maxWidth: .infinity)
                // Larger than this, long words break in the middle.
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .id(step)
            }
            .scrollBounceBehavior(.basedOnSize)
            buttons
        }
        .background(JourneyVisual.pageBackground.ignoresSafeArea())
        .interactiveDismissDisabled()
        .accessibilityAction(.escape) { dismiss() }
    }

    private var help: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("chat.guard.help.title".localized).font(.headline).accessibilityAddTraits(.isHeader)
            Text("chat.guard.help.body".localized).font(.body).foregroundStyle(JourneyVisual.secondaryText).fixedSize(horizontal: false, vertical: true)
            ForEach([("ch", "147"), ("de", "116 111"), ("at", "147")], id: \.0) { country, number in
                Button { if let url = URL(string: "tel:\(number.filter(\.isNumber))") { openURL(url) } } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "phone.fill").font(.body.weight(.bold)).foregroundStyle(BusinessInk.ink).frame(width: 40, height: 40).background(JourneyVisual.lime, in: Circle())
                        VStack(alignment: .leading, spacing: 1) {
                            Text("chat.guard.help.\(country)".localized).font(.subheadline)
                            Text(number).font(.title3.weight(.black)).monospacedDigit()
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .transition(.opacity)
        .accessibilityIdentifier("chat.guard.help.list")
    }

    private var buttons: some View {
        VStack(spacing: 6) {
            // The safe way out is always the large button.
            BusinessPrimaryButton(title: (purpose == .received ? "chat.guard.skip" : "chat.guard.keep").localized) { dismiss() }
                .accessibilityIdentifier("chat.guard.leave")
            quiet("chat.guard.help", id: "chat.guard.help") { withAnimation(.easeOut(duration: 0.2)) { isHelpOpen.toggle() } }
            if step == 0 {
                quiet("common.continue", id: "chat.guard.next") { step = 1 }
            } else if purpose == .received {
                quiet("chat.guard.show", id: "chat.guard.show") {
                    show()
                    dismiss()
                }
            }
        }
        // The quiet ways must not outgrow the safe one, whose size is fixed.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(JourneyVisual.pageBackground)
    }

    private func quiet(_ key: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(key.localized).font(.body.weight(.bold)).foregroundStyle(JourneyVisual.primaryText).frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}
