import SwiftUI

/// Words in a line, the changed ones on lime. Read out as one sentence.
struct TrainerMarkedSentence: View {
    let old: String
    let new: String
    var size: CGFloat = 18

    var body: some View {
        FlowLayout(spacing: 5) {
            ForEach(Array(SpokenMatch.changedWords(from: old, to: new).enumerated()), id: \.offset) { _, word in
                Text(word.text)
                    .trainerFont(size, .bold)
                    .foregroundColor(word.isNew ? .black : JourneyVisual.primaryText)
                    .padding(.horizontal, word.isNew ? 6 : 0)
                    .padding(.vertical, 2)
                    .background(word.isNew ? JourneyVisual.lime : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(new)
    }
}

/// What comes under an answer: "Well said", or one better sentence with one reason.
struct TrainerCorrectionCard: View {
    let message: TrainerMessage
    let canRepeat: Bool
    let canPlay: Bool
    let play: (String) -> Void
    let practise: (String) -> Void
    let flag: () -> Void

    var body: some View {
        if message.isFlagged {
            Text("trainer.fix.flagged".trainer)
                .trainerFont(14, .semibold).foregroundColor(JourneyVisual.secondaryText)
                .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                if let correction = message.correction { fix(correction) } else { good }
                if let tip = message.tip, !tip.isEmpty { advice(tip) }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, message.correction == nil && message.tip == nil ? 10 : 16)
            .frame(maxWidth: message.correction == nil && message.tip == nil ? nil : .infinity, alignment: .leading)
            .trainerCard(JourneyVisual.softSurface, radius: 18, border: false)
            .paperworkRises()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(message.correction == nil ? "trainer.good" : "trainer.fix")
        }
    }

    private var good: some View {
        HStack(spacing: 9) {
            Image(systemName: "checkmark").font(.system(size: 11, weight: .black)).foregroundColor(.black)
                .frame(width: 24, height: 24).background(JourneyVisual.lime, in: Circle())
                .accessibilityHidden(true)
            Text("trainer.fix.good".trainer).trainerFont(15, .bold).foregroundColor(JourneyVisual.primaryText)
        }
    }

    private func fix(_ correction: TrainerCorrection) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("trainer.fix.title".trainer).trainerFont(13, .heavy).foregroundColor(JourneyVisual.secondaryText)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Menu {
                    Button("trainer.fix.flag".trainer, systemImage: "hand.thumbsdown", action: flag)
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold)).foregroundColor(JourneyVisual.secondaryText)
                        .frame(width: 44, height: 30).contentShape(Rectangle())
                }
                .accessibilityLabel("trainer.fix.more".trainer)
                .accessibilityIdentifier("trainer.fix.more")
            }
            TrainerMarkedSentence(old: message.text, new: correction.better)
            Text(correction.why)
                .trainerFont(15).foregroundColor(JourneyVisual.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("trainer.fix.why".trainer + ": " + correction.why)
            HStack(spacing: 10) {
                if canPlay { TrainerSpeakerButton(sentence: correction.better) { play(correction.better) } }
                if canRepeat {
                    Button { practise(correction.better) } label: {
                        Label("trainer.fix.repeat".trainer, systemImage: "mic.fill")
                            .trainerFont(14, .heavy, most: 1.6)
                            .foregroundColor(JourneyVisual.primaryText)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 40)
                            .background(JourneyVisual.pageBackground, in: Capsule())
                            .overlay { Capsule().strokeBorder(JourneyVisual.softBorder, lineWidth: 1.5) }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.96, hapticStyle: .light))
                    .accessibilityIdentifier("trainer.fix.repeat")
                }
            }
        }
    }

    private func advice(_ tip: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: "lightbulb.fill").font(.system(size: 14, weight: .bold)).foregroundColor(JourneyVisual.accentText).accessibilityHidden(true)
            Text("trainer.fix.tip".trainer + ": " + tip)
                .trainerFont(15, .semibold).foregroundColor(JourneyVisual.primaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
