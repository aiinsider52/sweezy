import Foundation

enum ListenerState: Equatable {
    case unknown, ready, downloading(Double), needsNetwork, unsupported, microphoneDenied

    /// The person can only type for now.
    var needsTyping: Bool {
        switch self {
        case .unknown, .ready: return false
        case .downloading, .needsNetwork, .unsupported, .microphoneDenied: return true
        }
    }
}

struct HeardAnswer: Equatable {
    var text = ""
    /// Words the phone was not sure about. The AI must not build a correction on them.
    var uncertain: [String] = []
}

/// Turns speech into text on the phone. No sound is ever written to a file or sent.
@MainActor
protocol TrainerListening: AnyObject {
    var state: ListenerState { get }
    var onState: ((ListenerState) -> Void)? { get set }
    /// Text so far. `open` is the part the phone may still change.
    var onText: ((_ settled: String, _ open: String) -> Void)? { get set }
    /// 0...1, about 20 times a second.
    var onLevel: ((Float) -> Void)? { get set }
    /// A phone call, headphones taken out or Siri. What was heard so far comes from `finish()`.
    var onInterruption: (() -> Void)? { get set }
    /// Loads the language. Asks no question about the microphone.
    func prepare(language: String, country: ResidenceCountry) async
    /// Asks for the microphone the first time.
    func start() async throws
    func finish() async -> HeardAnswer
    func cancel()
}
