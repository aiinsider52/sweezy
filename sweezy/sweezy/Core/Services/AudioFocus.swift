import Foundation

/// One voice at a time: a voice message, a recording, a text read aloud. Who starts takes over, and the one before stops.
@MainActor
enum AudioFocus {
    private static weak var owner: AnyObject?
    private static var stopOwner: (() -> Void)?

    static func take(_ newOwner: AnyObject, stop: @escaping () -> Void) {
        if let owner, owner !== newOwner { stopOwner?() }
        owner = newOwner
        stopOwner = stop
    }

    static func release(_ oldOwner: AnyObject) {
        guard owner === oldOwner else { return }
        owner = nil
        stopOwner = nil
    }

    static func isHeld(by candidate: AnyObject) -> Bool { owner === candidate }
}
