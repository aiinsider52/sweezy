import SwiftUI

/// The sentence in a bubble. The word that is being said lies on lime. The weight stays the same, so the lines never move.
struct SpokenBubbleText: View {
    let text: String
    @ObservedObject var voice: TrainerVoice

    var body: some View {
        if let word = voice.word, let range = Self.range(of: word, in: text) {
            Text("\(Text(text[..<range.lowerBound]))\(Text(text[range]).foregroundColor(.black).customAttribute(SpokenMark()))\(Text(text[range.upperBound...]))")
                .textRenderer(SpokenRenderer())
        } else {
            Text(text).textRenderer(SpokenRenderer())
        }
    }

    /// The word belongs to another copy of the sentence, so its place is counted again in this one.
    static func range(of word: SpokenWord, in text: String) -> Range<String.Index>? {
        guard word.text == text, let range = Range(NSRange(word.range, in: word.text), in: text), !range.isEmpty else { return nil }
        // Some voices count the space or the comma after the word to it.
        let end = text[range].lastIndex { $0.isLetter || $0.isNumber }.map { text.index(after: $0) } ?? range.upperBound
        return range.lowerBound < end ? range.lowerBound..<end : range
    }
}

private struct SpokenMark: TextAttribute {}

private struct SpokenRenderer: TextRenderer {
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            for run in line where run[SpokenMark.self] != nil {
                let box = run.typographicBounds.rect.insetBy(dx: -3, dy: -0.5)
                context.fill(Path(roundedRect: box, cornerRadius: 6, style: .continuous), with: .color(JourneyVisual.lime))
            }
            context.draw(line)
        }
    }
}
