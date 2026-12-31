import Foundation

/// The rules for texts that could not be sent. The queue itself is the list of messages: whatever is `.sending` or
/// `.waiting` there still has to go out, always with the same `client_message_id`, so the server never keeps it twice.
enum ChatTextQueue {
    /// What an error means for a text.
    enum Verdict: Equatable {
        /// The server was not reached. Waiting costs nothing.
        case unreachable
        /// The server broke down. If that happens again and again, the text itself may be the reason.
        case broken
        /// Too much at once. A minute later the same text goes through, so it only waits.
        case busy
        /// The server has read it and said no: blocked, closed, too many links. Only the person can send it again.
        case refused
    }

    /// How often one text was tried.
    struct Tries: Equatable {
        var all = 0
        var breakdowns = 0
    }

    static let pauses: [TimeInterval] = [2, 8, 30, 60]
    /// The server counts the messages of the last minute.
    static let pauseWhenBusy: TimeInterval = 60
    static let breakdownsBeforeFailure = 6
    /// Later than that nobody expects the text to go out any more.
    static let longestWait: TimeInterval = 24 * 60 * 60

    static func verdict(_ error: Error) -> Verdict {
        // An answer that is no message, for example the sign-in page of a hotel network.
        if error is DecodingError { return .broken }
        let error = error as NSError
        guard error.domain == "ChatAPI" else { return .unreachable }
        switch error.code {
        // 401: the session is over. The text waits until the same person signs in.
        case 0, 401, 408, 425: return .unreachable
        case 429: return .busy
        case 500...599: return .broken
        default: return .refused
        }
    }

    static func pause(after tries: Tries) -> TimeInterval { pauses[min(max(tries.all - 1, 0), pauses.count - 1)] }

    static func isTooOld(_ message: ChatMessage, now: Date = Date()) -> Bool { now.timeIntervalSince(message.createdAt) > longestWait }

    /// Texts go on waiting after a new start, unless they are too old. Photos and voice messages come back from their own queue.
    static func afterRestart(_ messages: [ChatMessage], now: Date = Date()) -> [ChatMessage] {
        messages.compactMap { message in
            guard message.isUnsent else { return message }
            guard message.media == nil else { return nil }
            var message = message
            if message.deliveryState != .failed { message.deliveryState = isTooOld(message, now: now) ? .failed : .waiting }
            return message
        }
    }
}
