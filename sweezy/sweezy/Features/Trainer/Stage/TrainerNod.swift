import Foundation

/// Decides when the partner nods while somebody speaks: in a small pause after new words, like people do.
struct TrainerNod {
    static let pause: TimeInterval = 0.45
    static let quiet: TimeInterval = 0.35
    static let rest: TimeInterval = 2.5
    static let loud: Float = 0.25

    private var words = 0
    private var nodded = 0
    private var lastText = TimeInterval.infinity
    private var quietSince: TimeInterval?
    private var lastNod = -TimeInterval.infinity

    mutating func hear(text: String, at time: TimeInterval) {
        let count = text.split(whereSeparator: \.isWhitespace).count
        // The recogniser takes words back sometimes.
        if count < nodded { nodded = count }
        words = count
        lastText = time
    }

    mutating func hear(level: Float, at time: TimeInterval) {
        if level > Self.loud { quietSince = nil } else if quietSince == nil { quietSince = time }
    }

    /// True once for every pause.
    mutating func isDue(at time: TimeInterval) -> Bool {
        guard words - nodded >= 2, time - lastText >= Self.pause, let quietSince, time - quietSince >= Self.quiet, time - lastNod >= Self.rest else { return false }
        nodded = words
        lastNod = time
        return true
    }

    mutating func reset() {
        let last = lastNod
        self = TrainerNod()
        lastNod = last
    }
}
