import ImageIO
import UIKit

/// The photos and voice messages of the chat: first from this phone, then from the server.
actor ChatMediaFiles {
    static let shared = ChatMediaFiles()

    typealias Load = @Sendable (_ messageID: String, _ variant: ChatMediaVariant) async throws -> Data

    /// The server stores nothing larger. Read from the head of the file, before a single pixel is decoded.
    static let maximumSide = 2048

    private let root: URL
    private let maximumBytes: Int
    private let load: Load
    private var userID: String?
    private var running: [String: Task<Data, Error>] = [:]
    /// At most four downloads at a time.
    private var freePlaces = 4
    private var queue: [CheckedContinuation<Void, Never>] = []

    init(root: URL = ChatFolders.root, maximumBytes: Int = 200_000_000, load: @escaping Load = { try await ChatMediaAPI.load(messageID: $0, variant: $1) }) {
        self.root = root
        self.maximumBytes = maximumBytes
        self.load = load
    }

    /// Whose files these are. Another person on the same phone has another folder.
    func open(userID: String?) {
        guard self.userID != userID else { return }
        self.userID = userID
        running.values.forEach { $0.cancel() }
        running = [:]
    }

    // MARK: Files

    /// `offline`: only what is on this phone.
    func data(for messageID: String, _ variant: ChatMediaVariant, offline: Bool = false) async throws -> Data {
        if let saved = saved(messageID, variant) { return saved }
        if offline { throw ChatMediaError.unavailable }
        let key = "\(messageID)-\(variant.rawValue)"
        if let task = running[key] { return try await task.value }
        let task = Task { try await self.download(messageID, variant) }
        running[key] = task
        defer { running[key] = nil }
        return try await task.value
    }

    private func download(_ messageID: String, _ variant: ChatMediaVariant) async throws -> Data {
        if freePlaces > 0 { freePlaces -= 1 } else { await withCheckedContinuation { queue.append($0) } }
        defer { if queue.isEmpty { freePlaces += 1 } else { queue.removeFirst().resume() } }
        try Task.checkCancellation()
        let data = try await load(messageID, variant)
        // On a locked phone nothing can be written. The voice message plays from memory all the same.
        keep(data, for: messageID, variant)
        return data
    }

    func keep(_ data: Data, for messageID: String, _ variant: ChatMediaVariant) {
        guard let url = url(messageID, variant), (try? data.write(to: url, options: [.atomic, .completeFileProtection])) != nil else { return }
        makeRoom()
    }

    func forget(messageID: String) {
        for variant in [ChatMediaVariant.thumb, .full, .audio] {
            if let url = url(messageID, variant) { try? FileManager.default.removeItem(at: url) }
        }
    }

    private func saved(_ messageID: String, _ variant: ChatMediaVariant) -> Data? {
        // A photo that was sent from this phone is here only in full.
        for variant in variant == .thumb ? [variant, .full] : [variant] {
            guard let url = url(messageID, variant), let data = try? Data(contentsOf: url), !data.isEmpty else { continue }
            // What was opened last goes last when room is needed.
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
            return data
        }
        return nil
    }

    private func url(_ messageID: String, _ variant: ChatMediaVariant) -> URL? {
        guard let userID, !userID.isEmpty else { return nil }
        return ChatFolders.media(userID: userID, in: root)
            .appendingPathComponent("\(ChatFolders.safeName(messageID))-\(variant.rawValue).\(variant == .audio ? "m4a" : "jpg")")
    }

    private func makeRoom() {
        guard let userID else { return }
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let files = ((try? FileManager.default.contentsOfDirectory(at: ChatFolders.media(userID: userID, in: root), includingPropertiesForKeys: Array(keys))) ?? [])
            .compactMap { url -> (url: URL, size: Int, date: Date)? in
                guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
                return (url, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
            }
        var total = files.reduce(0) { $0 + $1.size }
        guard total > maximumBytes else { return }
        for file in files.sorted(by: { $0.date < $1.date }) where total > maximumBytes {
            try? FileManager.default.removeItem(at: file.url)
            total -= file.size
        }
    }

    // MARK: Pictures

    /// Decoded to the size that is drawn.
    func image(for messageID: String, _ variant: ChatMediaVariant, maxPixel: Int, offline: Bool = false) async throws -> UIImage {
        let data = try await data(for: messageID, variant, offline: offline)
        return try await Task.detached(priority: .userInitiated) {
            guard let image = Self.decode(data, maxPixel: maxPixel) else { throw ChatMediaError.unusable }
            return image
        }.value
    }

    nonisolated static func decode(_ data: Data, maxPixel: Int) -> UIImage? {
        guard data.starts(with: [0xFF, 0xD8, 0xFF]),
              let source = CGImageSourceCreateWithData(data as CFData, [
                  kCGImageSourceShouldCache: false,
                  kCGImageSourceTypeIdentifierHint: "public.jpeg"
              ] as CFDictionary),
              CGImageSourceGetType(source) as String? == "public.jpeg",
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...maximumSide).contains(width), (1...maximumSide).contains(height) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: min(maxPixel, maximumSide)
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }
}
