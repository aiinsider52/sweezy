import Foundation

/// What the partner is doing. It never says whether an answer was right: praise belongs to the ring.
enum TrainerStageMood: Equatable {
    case arriving, waiting, speaking, reading, listening, checking, thinking, calm, goodbye, done

    /// `isInBeat`: the voice is about to begin. `isHolding`: the correction is read first, the next question is not shown yet.
    static func of(phase: TrainerConversation.Phase, isSpeaking: Bool, isInBeat: Bool, isHolding: Bool, isDone: Bool,
                   isMicrophoneOpen: Bool, isPractising: Bool, hasAnswers: Bool) -> TrainerStageMood {
        // "Repeat it" listens by itself, while the conversation is still waiting.
        if isMicrophoneOpen { return .listening }
        if isPractising { return .calm }
        switch phase {
        case .partnerSpeaking:
            if isHolding { return .reading }
            if isInBeat { return hasAnswers ? .calm : .arriving }
            return .speaking
        case .ready, .typing: return isSpeaking ? .speaking : .waiting
        case .listening: return .listening
        case .reviewing: return .checking
        case .sending: return .thinking
        case .failed: return .calm
        case .finished:
            if isHolding { return .reading }
            return isDone && (isSpeaking || isInBeat) ? .goodbye : .done
        }
    }
}

/// How much may move.
enum TrainerStageMotion: Equatable {
    case full
    /// Low Power Mode: no breath and no tilt, and the clock runs only while something happens.
    case spare
    /// Reduce Motion or a hot phone: still pictures that fade.
    case still

    static func of(reducesMotion: Bool, isHot: Bool, isLowPower: Bool) -> TrainerStageMotion {
        reducesMotion || isHot ? .still : isLowPower ? .spare : .full
    }

    /// Whether the picture needs a new frame 30 times a second.
    func runs(isActive: Bool, isCovered: Bool, mood: TrainerStageMood, isSpeaking: Bool, isBusy: Bool) -> Bool {
        guard self != .still, !isCovered else { return false }
        // The voice goes on while a call banner is shown, so the face does, too.
        guard isActive || isSpeaking else { return false }
        return self == .full || isSpeaking || isBusy || mood == .arriving
    }
}

/// What happens on the stage when an answer has been checked. At most one spark, one note and one tap of the phone.
struct TrainerAnswerCue: Equatable {
    var flies = false
    /// Volume of the note, `nil` for silence.
    var note: Float?
    /// Strength of the tap, `nil` for none.
    var tap: Double?

    static func of(hasCorrection: Bool, hasNotice: Bool, motion: TrainerStageMotion, isVoiceOn: Bool, isVoiceOverOn: Bool, isMicrophoneOpen: Bool) -> TrainerAnswerCue {
        // Somebody is really ill or in danger. Nothing glitters now.
        guard !hasNotice, !isMicrophoneOpen else { return TrainerAnswerCue() }
        let plays = isVoiceOn && !isVoiceOverOn
        return TrainerAnswerCue(flies: !hasCorrection && motion != .still, note: plays ? (hasCorrection ? 0.3 : 0.55) : nil, tap: hasCorrection ? 0.6 : 0.8)
    }
}
