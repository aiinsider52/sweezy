import SwiftUI
import Translation

/// A word somebody tapped in what the partner said.
struct TrainerWordPick: Identifiable, Equatable {
    let id = UUID()
    let word: String
    let sentence: String
    let sentenceMeaning: String
    let language: String
}

/// The words of a sentence, each of them can be tapped. It looks like plain text.
struct TrainerTapText: View {
    let text: String
    let tap: (String) -> Void

    var body: some View {
        Text(Self.linked(text))
            .tint(JourneyVisual.primaryText)
            .environment(\.openURL, OpenURLAction { url in
                if let word = Self.word(of: url, in: text) { tap(word) }
                return .handled
            })
    }

    static func linked(_ text: String) -> AttributedString {
        var result = AttributedString()
        for (index, part) in text.split(separator: " ", omittingEmptySubsequences: false).enumerated() {
            if index > 0 { result += AttributedString(" ") }
            var piece = AttributedString(String(part))
            if !clean(String(part)).isEmpty {
                piece.link = URL(string: "sweezy-word:\(index)")
                piece.foregroundColor = JourneyVisual.primaryText
                piece.underlineStyle = Text.LineStyle?.none
            }
            result += piece
        }
        return result
    }

    static func word(of url: URL, in text: String) -> String? {
        let parts = text.split(separator: " ", omittingEmptySubsequences: false)
        guard url.scheme == "sweezy-word", let index = Int(url.absoluteString.dropFirst("sweezy-word:".count)), parts.indices.contains(index) else { return nil }
        let word = clean(String(parts[index]))
        return word.isEmpty ? nil : word
    }

    /// Without the marks around it: „Guten → Guten, Tag! → Tag.
    static func clean(_ word: String) -> String {
        word.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
    }
}

/// What the word means, how it sounds, and one button that keeps it for practice.
struct TrainerWordCard: View {
    let pick: TrainerWordPick
    let canPlay: Bool
    let play: (String) -> Void
    @ObservedObject private var store = TrainerStore.shared
    @State private var meaning = ""
    @State private var isLooking = true
    @State private var configuration: TranslationSession.Configuration?
    @Environment(\.dismiss) private var dismiss

    private var known: TrainerWord? { store.progress.words.first { $0.language == pick.language && $0.german.caseInsensitiveCompare(pick.word) == .orderedSame } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(pick.word).trainerHeading(36).foregroundColor(JourneyVisual.primaryText).accessibilityAddTraits(.isHeader)
                    Group {
                        if let text = known?.meaning ?? (meaning.isEmpty ? nil : meaning) {
                            Text(text).foregroundColor(JourneyVisual.primaryText)
                        } else if isLooking {
                            ProgressView()
                        } else {
                            Text("trainer.word.none".trainer).foregroundColor(JourneyVisual.secondaryText)
                        }
                    }
                    .trainerFont(20, .bold, most: 1.6)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("trainer.word.meaning")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if canPlay { TrainerSpeakerButton(sentence: pick.word) { play(pick.word) } }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(pick.sentence).trainerFont(16, .bold).foregroundColor(JourneyVisual.primaryText)
                if !pick.sentenceMeaning.isEmpty { Text(pick.sentenceMeaning).trainerFont(15).foregroundColor(JourneyVisual.secondaryText) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            if known != nil {
                Label("trainer.word.kept".trainer, systemImage: "checkmark.circle.fill")
                    .trainerFont(16, .bold).foregroundColor(JourneyVisual.primaryText)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .accessibilityIdentifier("trainer.word.kept")
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            } else {
                Button(action: keep) { TrainerButtonLabel(title: "trainer.word.keep".trainer, icon: "plus") }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
                    .disabled(meaning.isEmpty)
                    .opacity(meaning.isEmpty ? 0.4 : 1)
                    .accessibilityIdentifier("trainer.word.keep")
            }
        }
        .padding(.horizontal, Editorial.pagePadding)
        .padding(.top, 30)
        .padding(.bottom, 12)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.35, dampingFraction: 0.75), value: known)
        .presentationBackground(JourneyVisual.pageBackground)
        .translationTask(configuration) { session in
            let answer = try? await session.translate(pick.word)
            meaning = answer?.targetText ?? ""
            isLooking = false
        }
        .task { await look() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("trainer.word.card")
    }

    /// The translation of the iPhone: free, private, and without the internet once the language is there.
    private func look() async {
        guard known == nil else { return isLooking = false }
        let from = Locale.Language(identifier: pick.language), to = Locale.Language(identifier: AppLanguage.current.rawValue)
        guard pick.language != AppLanguage.current.rawValue, await LanguageAvailability().status(from: from, to: to) != .unsupported else { return isLooking = false }
        configuration = .init(source: from, target: to)
        // Somebody may have refused the download.
        try? await Task.sleep(for: .seconds(12))
        isLooking = false
    }

    private func keep() {
        store.add([TrainerWord(language: pick.language, german: pick.word, meaning: meaning, example: pick.sentence, due: "")])
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}
