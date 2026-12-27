import SwiftUI
import Testing
@testable import sweezy

/// A fixed row of "random" numbers.
private func fixedRandom() -> () -> Double {
    var seed: UInt64 = 42
    return {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Double(seed >> 33) / Double(UInt64(1) << 31)
    }
}

private func spoken(_ word: String, in text: String) -> SpokenWord { SpokenWord(text: text, range: text.range(of: word)!) }

// MARK: Layout

@Suite struct TrainerStageLayoutTests {
    private static let max = TrainerStageInput(screen: CGSize(width: 402, height: 874), safeTop: 62, safeBottom: 34)
    private static let mini = TrainerStageInput(screen: CGSize(width: 375, height: 812), safeTop: 50, safeBottom: 34)
    private static let small = TrainerStageInput(screen: CGSize(width: 375, height: 667), safeTop: 20, safeBottom: 0)
    private static let pad = TrainerStageInput(screen: CGSize(width: 834, height: 1194), safeTop: 24, safeBottom: 20)

    private func size(_ input: TrainerStageInput, now: TrainerStageSize = .full, _ change: (inout TrainerStageInput) -> Void = { _ in }) -> TrainerStageSize {
        var input = input
        change(&input)
        return TrainerStageLayout.size(input, now: now)
    }

    @Test func heightsOfTheDesign() {
        #expect(TrainerStageSize.allCases.map { TrainerStageLayout.height(Self.max, $0) } == [322, 232, 126])
        #expect(TrainerStageSize.allCases.map { TrainerStageLayout.height(Self.mini, $0) } == [300, 220, 114])
        #expect(TrainerStageSize.allCases.map { TrainerStageLayout.height(Self.small, $0) } == [207, 152, 84])
        #expect(TrainerStageSize.allCases.map { TrainerStageLayout.height(Self.pad, $0) } == [400, 194, 88])
        #expect(TrainerStageLayout.text(Self.max, .full) == 362 && TrainerStageLayout.text(Self.small, .full) == 304)
    }

    @Test func aPhotoIsNeverHigherThanItsPlace() {
        for input in [Self.max, Self.mini, Self.small, Self.pad] {
            var photo = input
            photo.hasArt = false
            for size in TrainerStageSize.allCases {
                #expect(TrainerStageLayout.height(photo, size) <= min(TrainerStageLayout.height(input, size), input.safeTop + 180))
            }
        }
    }

    @Test func theFirstSizeWithEnoughTextWins() {
        for input in [Self.max, Self.mini, Self.small, Self.pad] { #expect(size(input) == .full) }
        #expect(size(Self.max) { $0.isLargeText = true } == .strip)
        #expect(size(Self.max) { $0.phase = .typing } == .strip)
        #expect(size(Self.max) { $0.hasCorrection = true } == .compact)
        #expect(size(Self.pad) { $0.hasCorrection = true } == .full)
        #expect(size(Self.small) { $0.hasCorrection = true; $0.panel = 330 } == .compact)
        #expect(size(Self.max) { $0.hasNotice = true } == .compact)
        #expect(size(Self.max) { $0.isPractising = true } == .compact)
        #expect(size(Self.max) { $0.hasScrolledUp = true } == .compact)
        // The longest live text on a small phone.
        #expect(size(Self.small) { $0.phase = .listening; $0.panel = 328 } == .full)
        #expect(size(Self.small) { $0.panel = 328 } == .compact)
    }

    @Test func typingKeepsOneSize() {
        for phase in [TrainerConversation.Phase.typing, .sending, .partnerSpeaking, .typing, .sending, .partnerSpeaking] {
            #expect(size(Self.max, now: .strip) { $0.answersByKeyboard = true; $0.phase = phase } == .strip)
        }
        #expect(size(Self.max, now: .strip) { $0.answersByKeyboard = true; $0.phase = .finished } == .full)
    }

    @Test func nothingGrowsWhileListening() {
        #expect(size(Self.max, now: .compact) { $0.phase = .listening } == .compact)
        #expect(size(Self.max, now: .strip) { $0.phase = .listening } == .strip)
        #expect(size(Self.max, now: .compact) { $0.phase = .ready } == .full)
    }

    @Test func nothingLiesOnAnythingElse() {
        for base in [Self.max, Self.mini, Self.small, Self.pad] {
            for hasArt in [true, false] {
                for size in TrainerStageSize.allCases {
                    var input = base
                    input.hasArt = hasArt
                    let layout = TrainerStageLayout(input, size: size)
                    #expect(!layout.gift.insetBy(dx: -4, dy: -4).intersects(layout.voice), "\(base.screen) \(size) \(hasArt)")
                    #expect(!layout.gift.intersects(layout.close))
                    #expect(layout.gift.minX >= 0 && layout.gift.maxX <= input.screen.width && layout.gift.minY >= input.safeTop)
                    guard size != .strip else { continue }
                    // The sheet begins under the object.
                    #expect(layout.gift.maxY <= layout.height - TrainerStageLayout.overlap)
                    guard layout.showsDesk else { continue }
                    #expect(layout.desk.minX <= 0 && layout.desk.maxX >= input.screen.width)
                    // The cup stands between 16 and 32 percent of the desk.
                    #expect(layout.desk.minX + 0.16 * layout.desk.width >= 0)
                }
            }
        }
    }
}

// MARK: Mood

@Suite struct TrainerStageMoodTests {
    private func mood(_ phase: TrainerConversation.Phase, speaking: Bool = false, beat: Bool = false, hold: Bool = false, done: Bool = false,
                      open: Bool = false, practice: Bool = false, answers: Bool = true) -> TrainerStageMood {
        .of(phase: phase, isSpeaking: speaking, isInBeat: beat, isHolding: hold, isDone: done, isMicrophoneOpen: open, isPractising: practice, hasAnswers: answers)
    }

    @Test func everyPhaseHasItsMood() {
        #expect(mood(.partnerSpeaking, beat: true, answers: false) == .arriving)
        #expect(mood(.partnerSpeaking, beat: true) == .calm)
        #expect(mood(.partnerSpeaking, speaking: true) == .speaking)
        #expect(mood(.partnerSpeaking, beat: true, hold: true) == .reading)
        #expect(mood(.ready) == .waiting && mood(.typing) == .waiting && mood(.typing, speaking: true) == .speaking)
        #expect(mood(.listening, open: true) == .listening)
        #expect(mood(.reviewing) == .checking && mood(.sending) == .thinking && mood(.failed(.offline)) == .calm)
        #expect(mood(.ready, open: true, practice: true) == .listening && mood(.ready, practice: true) == .calm)
    }

    @Test func theGoodbye() {
        #expect(mood(.finished, beat: true, hold: true, done: true) == .reading)
        #expect(mood(.finished, beat: true, done: true) == .goodbye)
        #expect(mood(.finished, speaking: true, done: true) == .goodbye)
        #expect(mood(.finished, done: true) == .done)
    }

    @Test func whatMayMove() {
        #expect(TrainerStageMotion.of(reducesMotion: true, isHot: false, isLowPower: false) == .still)
        #expect(TrainerStageMotion.of(reducesMotion: false, isHot: true, isLowPower: true) == .still)
        #expect(TrainerStageMotion.of(reducesMotion: false, isHot: false, isLowPower: true) == .spare)
        func runs(_ motion: TrainerStageMotion, active: Bool = true, covered: Bool = false, mood: TrainerStageMood = .waiting, speaking: Bool = false, busy: Bool = false) -> Bool {
            motion.runs(isActive: active, isCovered: covered, mood: mood, isSpeaking: speaking, isBusy: busy)
        }
        #expect(runs(.full) && !runs(.still) && !runs(.still, speaking: true))
        #expect(!runs(.full, covered: true, speaking: true))
        // A call banner: the voice goes on, so the face does, too.
        #expect(runs(.full, active: false, speaking: true) && !runs(.full, active: false))
        #expect(!runs(.spare) && runs(.spare, speaking: true) && runs(.spare, busy: true) && runs(.spare, mood: .arriving))
    }

    @Test func atMostOneSignForAnAnswer() {
        func cue(correction: Bool = false, notice: Bool = false, motion: TrainerStageMotion = .full, voice: Bool = true, voiceOver: Bool = false, open: Bool = false) -> TrainerAnswerCue {
            .of(hasCorrection: correction, hasNotice: notice, motion: motion, isVoiceOn: voice, isVoiceOverOn: voiceOver, isMicrophoneOpen: open)
        }
        #expect(cue() == TrainerAnswerCue(flies: true, note: 0.55, tap: 0.8))
        #expect(cue(correction: true) == TrainerAnswerCue(flies: false, note: 0.3, tap: 0.6))
        #expect(cue(notice: true) == TrainerAnswerCue() && cue(open: true) == TrainerAnswerCue())
        #expect(cue(voice: false).note == nil && cue(voiceOver: true).note == nil)
        #expect(cue(motion: .still) == TrainerAnswerCue(flies: false, note: 0.55, tap: 0.8))
    }
}

// MARK: Mouth

@Suite struct TrainerMouthTests {
    private func shapes(_ word: String, _ language: String = "de") -> [TrainerMouthShape] { TrainerSpelling.shapes(for: word, language: language) }

    @Test func lettersBecomeShapes() {
        #expect(shapes("Banane") == [.rest, .open, .narrow, .open, .narrow])
        #expect(shapes("Schule") == [.round, .narrow, .round, .narrow])
        #expect(shapes("heute") == [.round, .narrow, .rest, .narrow])
        #expect(shapes("Bäume") == [.rest, .round, .narrow, .rest, .narrow])
        #expect(shapes("mein") == [.rest, .open, .narrow] && shapes("Haus") == [.open, .round])
        #expect(shapes("eau", "fr") == [.round] && shapes("j'ai", "fr") == [.open, .narrow] && shapes("moi", "fr") == [.rest, .round, .open])
        #expect(shapes("parlent", "fr") == [.rest, .open])
        #expect(shapes("дякую", "uk") == [.open, .round, .narrow, .round])
        #expect(shapes("pst") == [.rest] && shapes("st") == [.narrow] && shapes("...").isEmpty)
    }

    @Test func neverTwoEqualShapesInARow() {
        for word in ["Banane", "Schule", "kommen", "Krankschreibung", "Entschuldigung", "Seeelefant", "Kooperation", "Aarau", "uuu"] {
            let shapes = shapes(word)
            #expect(zip(shapes, shapes.dropFirst()).allSatisfy { $0 != $1 }, "\(word) \(shapes)")
        }
    }

    @Test func everyGermanSentenceMovesTheMouth() {
        for scene in TrainerScene.allCases {
            for level in TrainerLevel.allCases {
                let sentences = [TrainerContent.shared.opening(TrainerTopic(scene: scene, level: level)).text] + TrainerContent.shared.phrases(scene, level).map(\.de)
                for word in sentences.joined(separator: " ").split(separator: " ") where word.contains(where: \.isLetter) {
                    #expect(!shapes(String(word)).isEmpty, "\(word)")
                }
            }
        }
    }

    @Test func noShapeIsTooShortToSee() {
        var mouth = TrainerMouth(language: "de")
        for word in ["Krankschreibung", "ja", "Aufenthaltsbewilligung"] {
            mouth.say(spoken(word, in: word), at: 10)
            let starts = mouth.timeline.dropLast().map(\.start)
            #expect(zip(starts, starts.dropFirst()).allSatisfy { $1 - $0 >= TrainerMouth.shortest - 0.0001 }, "\(word)")
        }
        // The first vowel is never dropped.
        #expect(TrainerMouth.fit([.rest, .open, .narrow, .rest, .narrow], into: 0.09) == [.open])
    }

    @Test func numbersMoveTheMouthAndTeachNothing() {
        for text in ["14.30", "1500", "z. B."] {
            var mouth = TrainerMouth(language: "de")
            let before = mouth.pace
            mouth.say(SpokenWord(text: text, range: text.startIndex..<text.endIndex), at: 0)
            mouth.say(spoken("Tage", in: "Tage da"), at: 1.4)
            #expect(mouth.pace == before, "\(text)")
        }
        var mouth = TrainerMouth(language: "de")
        mouth.say(spoken("1500", in: "1500"), at: 0)
        #expect(Swift.Set(mouth.timeline.map(\.shape)).count == 3 && mouth.shape(at: 1.41) == .rest)
    }

    @Test func thePaceIsLearned() {
        for comma in ["", ","] {
            let text = "Fieber\(comma) Husten Wetter Kinder Mutter"
            var mouth = TrainerMouth(language: "de"), time = 0.0
            for _ in 0..<2 {
                for word in ["Fieber", "Husten", "Wetter", "Kinder", "Mutter"] {
                    mouth.say(spoken(word, in: text), at: time)
                    time += 0.6
                }
            }
            #expect(abs(mouth.pace - 0.1) < 0.01, "\(comma) \(mouth.pace)")
        }
    }

    @Test func theMouthWaitsForTheSoundAndShutsWithIt() {
        var mouth = TrainerMouth(language: "de")
        mouth.begin(at: 0)
        #expect(stride(from: 0, to: 3, by: 0.1).allSatisfy { mouth.shape(at: $0) == .rest })
        mouth.say(spoken("Banane", in: "Banane essen"), at: 3)
        #expect(stride(from: 3, to: 3.3, by: 0.05).contains { mouth.shape(at: $0) == .open })
        mouth.close(at: 3.2)
        #expect(mouth.shape(at: 3.28) == .rest)
        // A voice that never tells its words.
        mouth.noticeDeafVoice()
        mouth.begin(at: 5)
        #expect(Swift.Set(stride(from: 5, to: 7, by: 0.05).map { mouth.shape(at: $0) }).count == 3)
        mouth.close(at: 7)
        #expect(mouth.shape(at: 7.08) == .rest)
    }
}

// MARK: Nod

@Suite struct TrainerNodTests {
    /// `#expect` cannot change a value, so the nod lives in an object here.
    private final class Ear {
        private var nod = TrainerNod()
        func hear(text: String, at time: TimeInterval) { nod.hear(text: text, at: time) }
        func hear(level: Float, at time: TimeInterval) { nod.hear(level: level, at: time) }
        func isDue(at time: TimeInterval) -> Bool { nod.isDue(at: time) }
        func reset() { nod.reset() }
    }

    @Test func aNodComesInThePauseAfterNewWords() {
        let nod = Ear()
        nod.hear(text: "Ich habe", at: 1)
        nod.hear(level: 0.6, at: 1.4)
        #expect(!nod.isDue(at: 1.6))
        nod.hear(level: 0.05, at: 1.7)
        #expect(!nod.isDue(at: 1.9))
        #expect(nod.isDue(at: 2.1))
        #expect(!nod.isDue(at: 2.2))
        // New words, but too early for the next nod.
        nod.hear(text: "Ich habe seit gestern", at: 2.5)
        #expect(!nod.isDue(at: 4))
        #expect(nod.isDue(at: 4.7))
    }

    @Test func noNodWhileWordsArriveOrForOneWord() {
        let nod = Ear()
        nod.hear(level: 0, at: 0)
        for second in 1...10 {
            nod.hear(text: Array(repeating: "Wort", count: second).joined(separator: " "), at: Double(second) * 0.3)
            #expect(!nod.isDue(at: Double(second) * 0.3 + 0.2))
        }
        nod.reset()
        nod.hear(level: 0, at: 10)
        nod.hear(text: "Ja", at: 10)
        #expect(!nod.isDue(at: 12))
    }
}

// MARK: Actor

@MainActor
@Suite struct TrainerActorTests {
    @Test func tenMinutesStayWithinTheLimits() {
        let random = fixedRandom()
        let actor = TrainerActor(scene: .interview, random: random)
        let moods: [TrainerStageMood] = [.arriving, .speaking, .waiting, .listening, .checking, .thinking, .calm, .reading]
        let text = "Guten Tag, was kann ich heute für Sie tun?"
        let words = text.split(separator: " ")
        var time = 1000.0, blinks = 0, wasShut = false, isNodding = false
        while time < 1600 {
            time += 1.0 / 30
            if random() < 0.004 { actor.set(moods[Int(random() * Double(moods.count))], at: time) }
            if random() < 0.004 { actor.send(.nod, at: time) }
            if random() < 0.001 { actor.send(.encourage, at: time) }
            if random() < 0.05 {
                let word = words[Int(random() * Double(words.count))]
                actor.send(.word(SpokenWord(text: text, range: word.startIndex..<word.endIndex)), at: time)
            }
            if random() < 0.02 { actor.send(.silence, at: time) }
            let pose = actor.pose(at: time)
            #expect(pose == actor.pose(at: time))
            #expect(abs(pose.angle) <= 2 && abs(pose.shift.height) <= 4 && (0...1.5).contains(pose.breath) && (1...1.015).contains(pose.lean))
            // Mouth and eyes smile together. In the blink between them the eyes are shut.
            if pose.mouth == .smile { #expect(pose.eyes == .smile || pose.eyes == .shut) }
            if pose.eyes == .smile { #expect(pose.mouth == .smile) }
            isNodding = actor.isNodding
            if isNodding { #expect(pose.eyes != .shut) }
            if pose.eyes == .shut, !wasShut { blinks += 1 }
            wasShut = pose.eyes == .shut
        }
        #expect((90...400).contains(blinks), "\(blinks)")
    }

    @Test func theFirstLook() {
        let actor = TrainerActor(scene: .interview, random: { 0.5 })
        actor.set(.arriving, at: 0)
        #expect(actor.pose(at: 0.03).eyes == .down)
        var last = TrainerPose()
        for frame in 2...30 { last = actor.pose(at: Double(frame) / 30) }
        #expect(last.eyes == .smile && last.mouth == .smile && last.shift.height < -2)
        // The first word ends the smile.
        actor.send(.word(spoken("Guten", in: "Guten Tag")), at: 1.01)
        #expect(actor.pose(at: 1.04).eyes != .smile && actor.pose(at: 1.08).mouth != .smile)
    }

    /// Praise belongs to the ring. The partner only nods.
    @Test func nobodySmilesAtGoodGrammar() {
        let actor = TrainerActor(scene: .interview, random: { 0.5 })
        actor.set(.thinking, at: 0)
        for frame in 1...60 { _ = actor.pose(at: Double(frame) / 30) }
        actor.send(.nod, at: 2.01)
        actor.set(.calm, at: 2.02)
        var deepest = 0.0
        for frame in 61...120 {
            let pose = actor.pose(at: Double(frame) / 30)
            #expect(pose.mouth != .smile && pose.eyes != .smile)
            deepest = max(deepest, pose.shift.height)
        }
        #expect(deepest > 2.5)
    }

    @Test func noSmileInTheDoctorSceneOrWithANotice() {
        for (scene, allowed) in [(TrainerScene.doctor, true), (.interview, false)] {
            let actor = TrainerActor(scene: scene, random: { 0.5 })
            actor.allowsSmile = allowed
            actor.set(.waiting, at: 0)
            actor.send(.encourage, at: 1)
            #expect(stride(from: 1.0, to: 3, by: 1.0 / 30).allSatisfy { actor.pose(at: $0).mouth != .smile })
        }
    }

    @Test func aStillActorNeverMoves() {
        for isStill in [true, false] {
            let actor = TrainerActor(scene: .interview, isStill: isStill, random: fixedRandom())
            actor.motion = .still
            actor.set(.listening, at: 0)
            actor.send(.nod, at: 1)
            actor.send(.word(spoken("Tag", in: "Guten Tag")), at: 1)
            for second in stride(from: 1.0, to: 30, by: 0.1) {
                let pose = actor.pose(at: second)
                #expect(pose.shift == .zero && pose.angle == 0 && pose.breath == 0 && pose.lean == 1 && pose.mouth == .rest && pose.eyes != .shut)
            }
        }
    }
}

// MARK: Set, voice and words

@MainActor
@Suite struct TrainerSetTests {
    @Test func theFaceFollowsTheVoice() {
        #expect(TrainerPerson.of(.male) == .jonas && TrainerPerson.of(.female) == .klara && TrainerPerson.of(.unspecified) == .klara)
    }

    @Test func aSceneHasEverythingOrFallsBack() {
        let rigs = ["klara": TrainerRig(), "jonas": TrainerRig()]
        for scene in TrainerScene.allCases {
            let empty = TrainerSet(scene: scene, rigs: [:], has: { _ in false })
            #expect(empty.art == nil && empty.gift == nil && UIImage(systemName: empty.symbol) != nil)
            let full = TrainerSet(scene: scene, gender: .male, rigs: rigs, has: { _ in true })
            #expect(scene == .phone ? full.art == nil : full.art?.person == .jonas)
            #expect(TrainerSet(scene: scene, rigs: rigs, has: { !$0.contains("desk") }).art == nil)
            // Without a room of its own a still picture stands behind the partner.
            let photo = TrainerSet(scene: scene, rigs: rigs, has: { !$0.contains("trainer-room") }).art
            #expect(scene == .phone ? photo == nil : photo?.isPhoto == true && photo?.room == "trainer-view-\(scene.rawValue)")
        }
        #expect(TrainerSet(scene: .office, gender: .male, rigs: rigs, has: { !$0.contains("jonas") }).art?.person == .klara)
        // What is in the app today.
        for scene in TrainerScene.allCases { #expect((TrainerSet(scene: scene).art != nil) == (scene != .phone), "\(scene)") }
    }

    @Test func missingPatchesHaveAnAnswer() {
        var rig = TrainerRig()
        rig.missing = ["mouth-round", "eyes-down", "eyes-smile"]
        #expect(rig.shown(TrainerPose(mouth: .round)).mouth == .narrow && rig.shown(TrainerPose(mouth: .open)).mouth == .open)
        let down = rig.shown(TrainerPose(eyes: .down))
        #expect(down.eyes == .shut && down.extraTilt > 0)
        let smile = rig.shown(TrainerPose(mouth: .smile, eyes: .smile))
        #expect(smile.mouth == .rest && smile.eyes == .open)
        rig.missing = Swift.Set(TrainerMouthShape.allCases.map { "mouth-\($0.rawValue)" } + TrainerEyes.allCases.map { "eyes-\($0.rawValue)" })
        for mouth in TrainerMouthShape.allCases { #expect(rig.shown(TrainerPose(mouth: mouth, eyes: .down)).mouth == .rest) }
    }

    @Test func theRigCanBeReadFromItsFile() throws {
        let data = try JSONEncoder().encode(["klara": TrainerRig()])
        #expect(try JSONDecoder().decode([String: TrainerRig].self, from: data) == ["klara": TrainerRig()])
    }

    /// The real pictures: every patch is there and has the shape of its box, so that no face is stretched.
    @Test func klaraFitsHerRig() throws {
        let rig = try #require(TrainerRig.all["klara"])
        let base = try #require(UIImage(named: "trainer-klara-base")).size
        #expect(base.width == base.height && rig != TrainerRig())
        for (part, box) in TrainerMouthShape.allCases.filter({ $0 != .rest }).map({ ("mouth-\($0.rawValue)", $0 == .smile ? rig.smile : rig.mouth) })
            + TrainerEyes.allCases.filter({ $0 != .open }).map({ ("eyes-\($0.rawValue)", rig.eyes) }) where !rig.missing.contains(part) {
            let patch = try #require(UIImage(named: "trainer-klara-\(part)"), "\(part)").size
            #expect(abs(patch.width - box.width * base.width) <= 1.5 && abs(patch.height - box.height * base.height) <= 1.5, "\(part) \(patch)")
        }
    }

    @Test func theRoundFaceAndTheSeatFollowTheRig() throws {
        // The numbers of the design: around (0.50, 0.28), half of the picture.
        let usual = TrainerRig().head
        #expect(abs(usual.x + usual.width / 2 - 0.5) < 0.001 && abs(usual.y + usual.height / 2 - 0.28) < 0.001 && abs(usual.width - 0.5) < 0.001)
        let klara = try #require(TrainerRig.all["klara"]).head
        #expect(klara.x >= 0 && klara.y >= 0 && klara.y + klara.height < 0.6 && klara.width == klara.height)
        var input = TrainerStageInput(screen: CGSize(width: 402, height: 874), safeTop: 62, safeBottom: 34)
        let middle = TrainerStageLayout(input, size: .full)
        input.headX = 0.6
        let moved = TrainerStageLayout(input, size: .full)
        #expect(abs(moved.partner.minX + 0.6 * moved.partner.width - middle.partner.midX) < 0.001 && moved.gift == middle.gift)
    }

    @Test func theSteamIsAboveTheCupAndTheGiftBesideIt() {
        for screen in [CGSize(width: 375, height: 812), CGSize(width: 402, height: 874), CGSize(width: 834, height: 1194)] {
            for size in [TrainerStageSize.full, .compact] {
                let layout = TrainerStageLayout(TrainerStageInput(screen: screen, safeTop: 50, safeBottom: 34), size: size)
                let rim = CGPoint(x: layout.desk.minX + TrainerStageLayout.cup.x * layout.desk.width, y: layout.desk.minY + TrainerStageLayout.cup.y * layout.desk.height)
                #expect(abs(layout.steam.midX - rim.x) < 0.001 && abs(layout.steam.maxY - rim.y) < 0.001)
                #expect(rim.x > 20 && layout.gift.minX > rim.x + 0.05 * layout.desk.width, "\(screen) \(size)")
            }
        }
    }

    /// Drawn pictures show that the view puts the patches in the right places: every pixel of them is known.
    @Test func theViewPutsThePatchesOnTheFace() throws {
        let scene = TrainerScene.interview
        let old = TrainerArt.own
        TrainerArt.own = TrainerDrawnArt.images(for: scene)
        defer { TrainerArt.own = old }
        let art = try #require(TrainerSet(scene: scene, rigs: ["klara": TrainerRig()]).art)
        func pixel(_ pose: TrainerPose, _ x: CGFloat, _ y: CGFloat) throws -> [UInt8] {
            let renderer = ImageRenderer(content: TrainerPartnerView(art: art, pose: pose, size: 200, canBend: false))
            renderer.scale = 1
            let image = try #require(renderer.cgImage)
            var bytes = [UInt8](repeating: 0, count: 4)
            let context = try #require(CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: -x * 200, y: -(1 - y) * 200, width: 200, height: 200))
            return bytes
        }
        // Just above the closed lips: skin with a closed mouth, lip with an open one.
        let closed = try pixel(TrainerPose(), 0.5, 0.385), open = try pixel(TrainerPose(mouth: .open), 0.5, 0.385)
        #expect(closed[1] > 170 && open[1] < 120, "\(closed) \(open)")
        // The pupil is black, a closed lid is not.
        let pupil = try pixel(TrainerPose(), 0.43, 0.28), lid = try pixel(TrainerPose(eyes: .shut), 0.43, 0.265)
        #expect(pupil[0] < 60 && lid[0] > 170, "\(pupil) \(lid)")
    }

    @Test func theShaderIsInTheApp() { #expect(TrainerPartnerView.hasShader) }

    @Test func thereAreTenNotes() throws {
        for index in 0..<10 {
            let player = try AVAudioPlayerProbe.duration(#require(TrainerChime.url(index)))
            #expect((0.3...0.5).contains(player), "\(index) \(player)")
        }
        #expect(TrainerChime.url(10) == nil)
    }

    @Test func theSpokenWordIsFoundInTheBubble() throws {
        let text = "Grüezi 👋🏽 Frau Bär, heisst die Straße wirklich so? Ja, die Straße."
        let bridged = String(NSString(string: text))
        let places = text.ranges(of: "Straße")
        for place in places {
            let word = SpokenWord(text: bridged, range: try #require(Range(NSRange(place, in: text), in: bridged)))
            #expect(SpokenBubbleText.range(of: word, in: text) == place)
        }
        #expect(places.count == 2)
        // The comma stays outside.
        let comma = SpokenWord(text: text, range: try #require(text.range(of: "Bär,")))
        #expect(SpokenBubbleText.range(of: comma, in: text).map { String(text[$0]) } == "Bär")
        #expect(SpokenBubbleText.range(of: comma, in: "Etwas anderes") == nil)
    }

    @Test func wordsWaitForBluetoothAndAreDroppedAtTheEnd() async throws {
        let voice = TrainerVoice(latency: { 0.12 })
        voice.hear(spoken("Guten", in: "Guten Tag"))
        #expect(voice.word == nil)
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(voice.word?.word == "Guten")
        voice.hear(spoken("Tag", in: "Guten Tag"))
        voice.hear(nil)
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(voice.word == nil)
        let near = TrainerVoice(latency: { 0.02 })
        near.hear(spoken("Tag", in: "Guten Tag"))
        #expect(near.word?.word == "Tag")
    }
}

import AVFoundation
private enum AVAudioPlayerProbe {
    static func duration(_ url: URL) throws -> TimeInterval { try AVAudioPlayer(contentsOf: url).duration }
}
