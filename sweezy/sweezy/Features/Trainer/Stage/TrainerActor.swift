import SwiftUI

enum TrainerEyes: String, CaseIterable { case open, shut, down, smile }

/// One moment of the partner. Everything is small on purpose.
struct TrainerPose: Equatable {
    static let mostTilt = 2.0, mostNod = 4.0, mostBreath = 1.5, mostLean = 1.015

    var mouth = TrainerMouthShape.rest
    var eyes = TrainerEyes.open
    /// Points in a square of 267, in degrees and as a factor.
    var shift = CGSize.zero
    var angle = 0.0
    var breath = 0.0
    var lean = 1.0
}

/// Plays the partner. Moods, events and the time go in, a pose comes out. The same time gives the same pose.
@MainActor
final class TrainerActor {
    enum Event {
        /// The voice says a word, or has stopped.
        case word(SpokenWord), silence
        /// A sentence of several words is over and the voice has told none of them.
        case deafVoice
        case nod
        /// A new word was understood while the person speaks.
        case heard
        /// Nobody has said anything for a while.
        case encourage
        /// Nothing was understood.
        case puzzled
    }

    var motion = TrainerStageMotion.full
    /// Nobody smiles while a safety notice is shown.
    var allowsSmile = true

    private let scene: TrainerScene
    private let random: () -> Double
    /// For pictures: one quiet face that never moves.
    private let isStill: Bool
    private let lookUpAfter: TimeInterval

    private var mood = TrainerStageMood.waiting
    private var moodSince: TimeInterval = 0
    private var hasStarted = false
    private var mouth: TrainerMouth
    private var isTalking = false
    private var wordsInSentence = 0

    private var eyes = TrainerEyes.open
    private var isSmiling = false
    private var smilesUntil: TimeInterval = 0
    private var blinkStart: TimeInterval?
    private var blinksTwice = false
    private var nextBlink: TimeInterval = 0
    private var glanceStart: TimeInterval?
    private var glanceEnd: TimeInterval = 0
    private var nextGlance: TimeInterval = 0
    private var lastHeard: TimeInterval = 0

    private var nodStart: TimeInterval?
    var isNodding: Bool { nodStart != nil }
    private var nodSize = 0.0
    private var nodLength = 0.42
    private var wantsNod = false
    private var tiltUntil: TimeInterval = 0
    private var tilt = 0.0
    private var dipUntil: TimeInterval = 0
    private var liftUntil: TimeInterval = 0
    private var hasNoddedForThinking = false

    private var angle = (value: 0.0, speed: 0.0), height = (value: 0.0, speed: 0.0), lean = (value: 0.0, speed: 0.0)
    private var last: (time: TimeInterval, pose: TrainerPose)?
    /// The pose of the frame before, so that a new mouth can be blended in once.
    private(set) var previous: TrainerPose?
    private var shown: TrainerPose?
    private var lastFrame: TimeInterval?

    private static let blinkLength = 0.14
    private static let shutPart = 0.035...0.105

    init(scene: TrainerScene, language: String = "de", pace: Double = 1, isFirstInScene: Bool = true, isStill: Bool = false,
         random: @escaping () -> Double = { .random(in: 0..<1) }) {
        self.scene = scene
        self.random = random
        self.isStill = isStill
        lookUpAfter = isFirstInScene ? 0.25 : 0.05
        mouth = TrainerMouth(language: language, factor: pace)
    }

    // MARK: What happens

    func set(_ mood: TrainerStageMood, at time: TimeInterval) {
        begin(at: time)
        guard mood != self.mood else { return }
        let before = self.mood
        self.mood = mood
        moodSince = time
        hasNoddedForThinking = false
        glanceStart = nil
        last = nil
        switch mood {
        case .arriving:
            eyes = .down
            isSmiling = false
            liftUntil = time + lookUpAfter + 1.5
            smile(from: time, for: lookUpAfter + 1.5)
        case .listening:
            lastHeard = time
            nextGlance = time + 2 + 2 * random()
            isTalking = false
        case .done where before != .done:
            nod(3)
            smile(from: time, for: 2.5)
        case .speaking where mouth.isDeaf:
            isTalking = true
            isSmiling = false
            if eyes == .smile { eyes = .open }
            smilesUntil = 0
            mouth.begin(at: time)
        case .goodbye: smile(from: time, for: 1.5)
        default: break
        }
    }

    func send(_ event: Event, at time: TimeInterval) {
        begin(at: time)
        last = nil
        switch event {
        case .word(let word):
            if !isTalking {
                isTalking = true
                wordsInSentence = 0
                dipUntil = time + 0.35
                mouth.begin(at: time)
            }
            wordsInSentence += 1
            // The smile was the bridge to the first word.
            smilesUntil = 0
            isSmiling = false
            liftUntil = 0
            if eyes == .smile { eyes = .open }
            mouth.say(word, at: time)
        case .silence:
            isTalking = false
            mouth.close(at: time)
        case .deafVoice: mouth.noticeDeafVoice()
        case .nod: nod(3 + random())
        case .heard: lastHeard = time
        case .encourage:
            tilt(1.5, from: time, for: 1.6)
            // Being ill is nothing to smile about.
            if scene != .doctor { smile(from: time, for: 0.6) }
        case .puzzled: tilt(2, from: time, for: 1.8)
        }
    }

    // MARK: One moment

    func pose(at time: TimeInterval) -> TrainerPose {
        begin(at: time)
        if let last, last.time == time { return last.pose }
        // After a pause of the clock nothing jumps.
        let step = min(max(time - (lastFrame ?? time - 1.0 / 30), 0), 1.0 / 15)
        decide(at: time)
        var pose = TrainerPose()
        let nod = nodOffset(at: time)
        if isStill || motion == .still {
            // Still pictures that fade: no lips, no blink, no movement.
            eyes = wantedEyes(at: time)
            isSmiling = eyes == .smile
            pose.eyes = eyes
            pose.mouth = isSmiling ? .smile : .rest
            nodStart = nil
            wantsNod = false
        } else {
            blink(at: time, isNodding: nodStart != nil)
            let isShut = blinkStart.map { start in
                let since = (time - start).truncatingRemainder(dividingBy: Self.blinkLength + 0.08)
                return Self.shutPart.contains(since)
            } ?? false
            pose.eyes = isShut ? .shut : eyes
            pose.mouth = isSmiling ? .smile : mouth.shape(at: time)
            let allowsTilt = motion == .full
            angle = Self.moved(angle, to: allowsTilt && time < tiltUntil ? tilt : 0, Spring(response: 0.5, dampingRatio: 0.85), step)
            height = Self.moved(height, to: time < dipUntil ? 1.5 : isLookingUp(at: time) ? -3 : 0, Spring(response: 0.4, dampingRatio: 0.82), step)
            lean = Self.moved(lean, to: mood == .listening ? 0.0148 : 0, Spring(response: 0.5, dampingRatio: 0.88), step)
            pose.angle = min(max(angle.value, -TrainerPose.mostTilt), TrainerPose.mostTilt)
            pose.shift.height = min(max(height.value + nod, -TrainerPose.mostNod), TrainerPose.mostNod)
            pose.lean = min(max(1 + lean.value, 1), TrainerPose.mostLean)
            if allowsTilt { pose.breath = TrainerPose.mostBreath * Self.breath(at: time - startTime) }
        }
        previous = shown
        lastFrame = time
        shown = pose
        last = (time, pose)
        return pose
    }

    /// In for 40 percent of 4.2 seconds, out for the rest.
    static func breath(at time: TimeInterval) -> Double {
        let part = (time / 4.2).truncatingRemainder(dividingBy: 1)
        let progress = part < 0.4 ? part / 0.4 : 1 - (part - 0.4) / 0.6
        return 0.5 - 0.5 * cos(.pi * progress)
    }

    // MARK: Parts

    private static func moved(_ now: (value: Double, speed: Double), to target: Double, _ spring: Spring, _ step: TimeInterval) -> (value: Double, speed: Double) {
        var value = now.value, speed = now.speed
        spring.update(value: &value, velocity: &speed, target: target, deltaTime: step)
        return (value, speed)
    }

    private var startTime: TimeInterval = 0

    private func begin(at time: TimeInterval) {
        guard !hasStarted else { return }
        hasStarted = true
        startTime = time
        moodSince = time
        nextBlink = time + 1 + 2 * random()
    }

    private func smile(from time: TimeInterval, for length: TimeInterval) {
        guard allowsSmile else { return }
        smilesUntil = time + length
    }

    private func tilt(_ degrees: Double, from time: TimeInterval, for length: TimeInterval) {
        tilt = random() < 0.5 ? degrees : -degrees
        tiltUntil = time + length
    }

    private func nod(_ size: Double, length: TimeInterval = 0.42) {
        nodSize = min(size, TrainerPose.mostNod)
        nodLength = length
        wantsNod = true
    }

    private func isLookingUp(at time: TimeInterval) -> Bool { time < liftUntil && time >= moodSince + lookUpAfter && mood == .arriving }

    private func decide(at time: TimeInterval) {
        if mood == .thinking, !hasNoddedForThinking {
            hasNoddedForThinking = true
            nod(3, length: 0.3)
        }
        if mood == .listening, glanceStart == nil, time >= nextGlance {
            glanceStart = time
            glanceEnd = time + 0.8 + 0.4 * random()
            // Nobody is stared at while looking for a word.
            let isSilent = time - lastHeard > 4
            nextGlance = glanceEnd + (isSilent ? 1.5 : 3) + (isSilent ? 1 : 2) * random()
        }
        if glanceStart != nil, time >= glanceEnd { glanceStart = nil }
        // A nod waits until the eyes are open again.
        if wantsNod, blinkStart == nil {
            wantsNod = false
            nodStart = time
        }
    }

    private func wantedEyes(at time: TimeInterval) -> TrainerEyes {
        let since = time - moodSince
        if mood == .arriving, since < lookUpAfter { return .down }
        if allowsSmile, !isTalking, time < smilesUntil { return .smile }
        switch mood {
        case .thinking where since >= 0.5:
            // Now and then a look up, so that nobody feels forgotten.
            return since > 6 && (since - 6).truncatingRemainder(dividingBy: 6) < 1.2 ? .open : .down
        case .listening: return glanceStart == nil ? .open : .down
        default: return .open
        }
    }

    /// Every new look and every smile begins behind closed eyelids.
    private func blink(at time: TimeInterval, isNodding: Bool) {
        let wanted = wantedEyes(at: time)
        if let start = blinkStart {
            let since = time - start
            if since >= Self.shutPart.lowerBound, eyes != wanted {
                eyes = wanted
                isSmiling = wanted == .smile
            }
            if since >= Self.blinkLength * (blinksTwice ? 2 : 1) + (blinksTwice ? 0.08 : 0) {
                blinkStart = nil
                nextBlink = time + 2.5 + 3.5 * random()
            }
            return
        }
        guard !isNodding, wanted != eyes || time >= nextBlink else { return }
        blinksTwice = wanted == eyes && random() < 0.125
        blinkStart = time
    }

    /// Down fast, up slowly.
    private func nodOffset(at time: TimeInterval) -> Double {
        guard let start = nodStart else { return 0 }
        let part = (time - start) / nodLength
        guard part < 1 else {
            nodStart = nil
            return 0
        }
        let progress = part < 0.35 ? part / 0.35 : 1 - (part - 0.35) / 0.65
        return nodSize * (0.5 - 0.5 * cos(.pi * progress))
    }
}
