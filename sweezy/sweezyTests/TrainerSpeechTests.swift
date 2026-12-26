import AVFoundation
import Foundation
import Testing
@testable import sweezy

/// The parts of listening and speaking that need no microphone.
@MainActor
struct TrainerSpeechTests {
    private func states(_ target: String, _ heard: String, _ language: String = "de") -> [SpokenMatch.State] {
        SpokenMatch.compare(target: target, heard: heard, language: language).words.map(\.state)
    }

    @Test func capitalsAndPunctuationDoNotMatter() {
        let match = SpokenMatch.compare(target: "Können Sie das bitte wiederholen?", heard: "können sie das bitte wiederholen", language: "de")
        #expect(match.isPerfect)
        #expect(match.words.map(\.text) == ["Können", "Sie", "das", "bitte", "wiederholen"])
    }

    @Test(arguments: ["Ich habe um 10 Uhr einen Termin.", "Ich habe um 10:00 Uhr einen Termin", "ich habe um zehn uhr einen termin"])
    func numbersMayBeWrittenAsDigits(_ heard: String) {
        #expect(SpokenMatch.compare(target: "Ich habe um zehn Uhr einen Termin.", heard: heard, language: "de").isPerfect)
    }

    @Test func longNumbersToo() {
        #expect(SpokenMatch.compare(target: "Meine Lohnvorstellung liegt bei sechstausend im Monat.", heard: "Meine Lohnvorstellung liegt bei 6000 im Monat", language: "de").isPerfect)
        #expect(SpokenMatch.compare(target: "Es sind einundzwanzig.", heard: "Es sind 21", language: "de").isPerfect)
    }

    @Test func numbersFollowTheLanguage() {
        #expect(SpokenMatch.compare(target: "J'ai dix ans d'expérience.", heard: "J’ai 10 ans d’expérience", language: "fr").isPerfect)
        #expect(SpokenMatch.compare(target: "I have ten years of experience.", heard: "I have 10 years of experience", language: "en").isPerfect)
        #expect(!SpokenMatch.compare(target: "J'ai dix ans d'expérience.", heard: "J'ai 10 ans d'expérience", language: "de").isPerfect)
    }

    @Test func swissAndGermanSpellingAreTheSame() {
        #expect(SpokenMatch.compare(target: "Das ist gross.", heard: "Das ist groß.", language: "de").isPerfect)
    }

    @Test func oneLetterInALongWordIsAlmostRight() {
        #expect(states("Ich habe seit drei Tagen Fieber.", "Ich habe seit drei Tage Fieber") == [.heard, .heard, .heard, .heard, .almost, .heard])
        // Short words are different words: "in" is not "im".
        #expect(states("Ich bin im Team.", "Ich bin in Team") == [.heard, .heard, .missed, .heard])
        // The place counts, not only the letters.
        #expect(states("Tagen Fieber drei", "Fieber drei Tage") == [.missed, .heard, .heard])
    }

    @Test func missingAndExtraWords() {
        #expect(states("Ich brauche einen Termin.", "Also ich brauche bitte einen Termin danke") == [.heard, .heard, .heard, .heard])
        #expect(states("Ich brauche einen Termin.", "Ich einen Termin") == [.heard, .missed, .heard, .heard])
        #expect(!SpokenMatch.compare(target: "Ich brauche einen Termin.", heard: "Ich einen Termin", language: "de").isGood)
        #expect(SpokenMatch.compare(target: "Ich nehme keine Medikamente mehr.", heard: "Ich nehme keine Medikamente", language: "de").isGood)
    }

    @Test func nothingHeardIsNotGood() {
        let match = SpokenMatch.compare(target: "Ich brauche einen Termin.", heard: "", language: "de")
        #expect(match.words.count == 4)
        #expect(!match.isGood)
        #expect(!SpokenMatch.compare(target: "", heard: "", language: "de").isGood)
    }

    @Test func aCorrectionMarksOnlyTheNewWords() {
        let words = SpokenMatch.changedWords(from: "Ich habe seit drei Tage Fieber", to: "Ich habe seit drei Tagen Fieber.")
        #expect(words.filter(\.isNew).map(\.text) == ["Tagen"])
        #expect(words.map(\.text).joined(separator: " ") == "Ich habe seit drei Tagen Fieber.")
    }

    // MARK: Voices and languages

    private let voices = [
        SpeechVoice(id: "com.apple.eloquence.de-DE.Eddy", language: "de-DE", quality: 1),
        SpeechVoice(id: "com.apple.voice.compact.de-DE.Anna", language: "de-DE", quality: 1),
        SpeechVoice(id: "com.apple.voice.compact.fr-FR.Thomas", language: "fr-FR", quality: 1),
        SpeechVoice(id: "com.apple.voice.enhanced.de-DE.Petra", language: "de-DE", quality: 2),
        SpeechVoice(id: "com.apple.voice.compact.de-CH.Urs", language: "de-CH", quality: 1),
        SpeechVoice(id: "com.apple.voice.premium.de-DE.Viktor", language: "de-DE", quality: 3)
    ]

    @Test func theBestVoiceWins() {
        func best(_ list: [SpeechVoice], _ country: ResidenceCountry = .switzerland) -> String? {
            SpeechVoice.best(for: "de", country: country, among: list)?.id
        }
        #expect(best(voices)?.contains("Viktor") == true)
        #expect(best(voices.filter { $0.quality < 3 })?.contains("Petra") == true)
        #expect(best(voices.filter { $0.quality < 2 })?.contains("Urs") == true)
        #expect(best(voices.filter { $0.quality < 2 }, .germany)?.contains("Anna") == true)
        #expect(best(Array(voices.prefix(1)))?.contains("Eddy") == true)
        #expect(best([]) == nil)
        #expect(SpeechVoice.best(for: "it", country: .switzerland, among: voices) == nil)
    }

    @Test func theCountryDecidesTheLocale() {
        #expect(SpeechLocale.identifiers(language: "de", country: .switzerland) == ["de-CH", "de-DE"])
        #expect(SpeechLocale.identifiers(language: "de", country: .austria) == ["de-AT", "de-DE"])
        #expect(SpeechLocale.identifiers(language: "de", country: .germany) == ["de-DE"])
        #expect(SpeechLocale.identifiers(language: "fr", country: .switzerland).first == "fr-CH")
        #expect(SpeechLocale.identifiers(language: "it", country: .austria) == ["it-IT"])
        #expect(SpeechLocale.identifiers(language: "uk", country: .germany) == ["uk-UA"])
    }

    @Test func beginnersHearSlowerSpeech() {
        let speeds = TrainerLevel.allCases.map { SpeechPace.level($0).factor }
        #expect(speeds == speeds.sorted())
        #expect(SpeechPace.slow.factor < speeds[0])
    }

    // MARK: Sound

    /// Without the change of the format there is no text and no error, so the length must be right.
    @Test func microphoneSoundIsConvertedForTheRecogniser() throws {
        let source = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let wanted = try #require(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true))
        var frames = 0, levels: [Float] = []
        let feed = try #require(AudioFeed(from: source, to: wanted, send: { frames += Int($0.frameLength) }, level: { levels.append($0) }))
        for part in 0..<20 {
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: source, frameCapacity: 2400))
            buffer.frameLength = 2400
            for index in 0..<2400 { buffer.floatChannelData?[0][index] = part < 10 ? 0 : 0.3 * sin(Float(index) * 0.06) }
            feed.take(buffer)
        }
        #expect(abs(frames - 16_000) < 200)
        #expect(levels.prefix(10).allSatisfy { $0 == 0 })
        #expect(levels.suffix(10).allSatisfy { $0 > 0.6 && $0 <= 1 })
    }
}
