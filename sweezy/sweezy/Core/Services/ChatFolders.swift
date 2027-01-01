import Foundation

/// Where the chat keeps files on this phone. "Delete the data on this phone" removes the whole folder.
enum ChatFolders {
    static let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("SweezyChat", isDirectory: true)

    /// Ids come from the server. Here they become file names, so nothing but letters, digits, "-" and "_" is left of them.
    static func safeName(_ id: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        return String(id.unicodeScalars.prefix(80).map { allowed.contains($0) ? Character(String($0)) : "_" })
    }

    /// Photos and voice messages that were loaded. Not in a backup: the server has them.
    static func media(userID: String, in root: URL = root) -> URL {
        folder("media", userID, in: root, protection: .complete)
    }

    /// Files on their way out. They can be read while the phone is locked, otherwise "send, then lock" would stop the sending.
    static func outbox(userID: String, in root: URL = root) -> URL {
        folder("outbox", userID, in: root, protection: .completeUntilFirstUserAuthentication)
    }

    private static func folder(_ name: String, _ userID: String, in root: URL, protection: FileProtectionType) -> URL {
        var folder = root.appendingPathComponent(name, isDirectory: true).appendingPathComponent(safeName(userID), isDirectory: true)
        if !FileManager.default.fileExists(atPath: folder.path) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: protection])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? folder.setResourceValues(values)
        }
        return folder
    }
}
