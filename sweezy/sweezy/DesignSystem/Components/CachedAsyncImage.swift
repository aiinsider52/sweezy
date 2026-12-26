//
//  CachedAsyncImage.swift
//  sweezy
//
//  Remote photos: downloaded once, decoded off the main thread to the size they are drawn at, kept in memory.
//

import SwiftUI
import UIKit
import ImageIO

// MARK: - Sizes

/// How sharp a photo has to be: its longest side in pixels. Uploads can be full camera pictures; decoding one of those for
/// a small card costs tens of megabytes and a visible hitch.
enum RemoteImageSize: Int, CaseIterable, Sendable {
    /// Avatars, logos and list thumbnails.
    case thumbnail = 360
    /// Cards that stand two or three in a row.
    case tile = 800
    /// Cards up to the width of the screen.
    case card = 1200
    /// The cover of a detail page.
    case cover = 1800
}

// MARK: - In-Memory Image Cache

/// Decoded photos, ready to draw. NSCache is safe to use from any thread and empties itself when memory runs low.
final class ImageMemoryCache: @unchecked Sendable {
    static let shared = ImageMemoryCache()

    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 300
        cache.totalCostLimit = 120 * 1024 * 1024
    }

    private func key(_ url: URL, _ size: RemoteImageSize) -> NSString {
        "\(size.rawValue)|\(url.absoluteString)" as NSString
    }

    func image(for url: URL, size: RemoteImageSize) -> UIImage? {
        cache.object(forKey: key(url, size))
    }

    /// The sharpest copy at hand, to show at once while the right size is prepared.
    func anyImage(for url: URL) -> UIImage? {
        for size in RemoteImageSize.allCases.reversed() {
            if let image = image(for: url, size: size) { return image }
        }
        return nil
    }

    func insert(_ image: UIImage, for url: URL, size: RemoteImageSize) {
        let pixels = image.size.width * image.scale * image.size.height * image.scale
        cache.setObject(image, forKey: key(url, size), cost: Int(pixels * 4))
    }
}

// MARK: - Loader

final class CachedImageLoader: ObservableObject {
    private static let maximumPixelDimension: CGFloat = 8_192
    @Published var image: UIImage?
    @Published var isLoading: Bool = false
    /// True once a download ended without an image (bad status, too big, not an image, offline).
    @Published private(set) var failed = false

    private let url: URL?
    private let size: RemoteImageSize
    private var hasRightSize = false
    private var task: Task<Void, Never>?

    init(url: URL?, size: RemoteImageSize = .card) {
        self.url = url
        self.size = size
        guard let url else { return }
        // A cached image shows on the first frame, so a photo seen in a list never blinks on the next screen.
        if let exact = ImageMemoryCache.shared.image(for: url, size: size) {
            image = exact
            hasRightSize = true
        } else {
            image = ImageMemoryCache.shared.anyImage(for: url)
        }
    }

    deinit {
        task?.cancel()
    }

    @MainActor
    func load() {
        guard !isLoading, !hasRightSize, let url else { return }

        if let cached = ImageMemoryCache.shared.image(for: url, size: size) {
            image = cached
            hasRightSize = true
            return
        }

        isLoading = true
        let size = size
        task = Task { [weak self] in
            let loaded = await Self.fetch(url, size: size)
            guard let self else { return }
            self.isLoading = false
            if let loaded {
                self.image = loaded
                self.hasRightSize = true
            } else if !Task.isCancelled, self.image == nil {
                self.failed = true
            }
        }
    }

    /// Downloads and decodes off the main thread. `nil` when there is no usable picture.
    nonisolated private static func fetch(_ url: URL, size: RemoteImageSize) async -> UIImage? {
        guard let (data, response) = try? await URLSession.shared.data(from: url, delegate: DownloadLimit()),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              data.count <= DownloadLimit.maximumBytes else { return nil }
        return await Task.detached(priority: .userInitiated) {
            guard let image = decode(data, size: size) else { return nil }
            ImageMemoryCache.shared.insert(image, for: url, size: size)
            return image
        }.value
    }

    /// Decodes straight to the size that is drawn, so a large photo never sits in memory at full size.
    nonisolated static func decode(_ data: Data, size: RemoteImageSize) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = properties[kCGImagePropertyPixelHeight] as? CGFloat,
              width <= maximumPixelDimension, height <= maximumPixelDimension else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: size.rawValue
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }
}

/// Stops a download that turns out far larger than any photo the app shows.
private final class DownloadLimit: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let maximumBytes = 12 * 1024 * 1024
    private var observation: NSKeyValueObservation?

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        observation = task.observe(\.countOfBytesReceived) { task, _ in
            if task.countOfBytesReceived > Int64(Self.maximumBytes) { task.cancel() }
        }
    }
}

// MARK: - SwiftUI Wrapper

struct CachedAsyncImage<Content: View, Placeholder: View>: View {
    private let url: URL?
    private let showsPlaceholderWhileLoading: Bool
    private let content: (Image) -> Content
    private let placeholder: () -> Placeholder
    
    @StateObject private var loader: CachedImageLoader
    
    /// - Parameter showsPlaceholderWhileLoading: pass `false` when the placeholder is artwork that
    ///   could be mistaken for the real photo; a quiet tone shows while loading and the
    ///   placeholder only when there is no photo to show.
    init(
        url: URL?,
        size: RemoteImageSize = .card,
        showsPlaceholderWhileLoading: Bool = true,
        @ViewBuilder content: @escaping (Image) -> Content,
        @ViewBuilder placeholder: @escaping () -> Placeholder
    ) {
        self.url = url
        self.showsPlaceholderWhileLoading = showsPlaceholderWhileLoading
        self.content = content
        self.placeholder = placeholder
        _loader = StateObject(wrappedValue: CachedImageLoader(url: url, size: size))
    }
    
    var body: some View {
        ZStack {
            if let uiImage = loader.image {
                content(Image(uiImage: uiImage))
                    .transition(.opacity)
            } else if url == nil || loader.failed || showsPlaceholderWhileLoading {
                placeholder()
            } else {
                ImageLoadingTone()
            }
        }
        .animation(.easeOut(duration: 0.22), value: loader.image != nil)
        .onAppear {
            loader.load()
        }
    }
}

/// The photo resized to fill or fit its frame: what `CachedAsyncImage` draws when no content is given.
struct CachedImageFill: View {
    let image: Image
    let contentMode: ContentMode

    var body: some View {
        image
            .resizable()
            .aspectRatio(contentMode: contentMode)
    }
}

extension CachedAsyncImage where Content == CachedImageFill {
    init(
        url: URL?,
        size: RemoteImageSize = .card,
        contentMode: ContentMode = .fill,
        showsPlaceholderWhileLoading: Bool = true,
        @ViewBuilder placeholder: @escaping () -> Placeholder
    ) {
        self.init(
            url: url,
            size: size,
            showsPlaceholderWhileLoading: showsPlaceholderWhileLoading,
            content: { CachedImageFill(image: $0, contentMode: contentMode) },
            placeholder: placeholder
        )
    }
}

/// The quiet fill a photo frame shows while its image downloads.
struct ImageLoadingTone: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.06))
            .accessibilityHidden(true)
    }
}
