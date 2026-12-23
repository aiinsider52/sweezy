//
//  CachedAsyncImage.swift
//  sweezy
//
//  Lightweight image loader with in‑memory cache to avoid repeated downloads.
//

import SwiftUI
import UIKit
import ImageIO

// MARK: - In-Memory Image Cache

final class ImageMemoryCache {
    static let shared = ImageMemoryCache()
    
    private let cache = NSCache<NSURL, UIImage>()
    
    private init() {
        cache.countLimit = 200          // up to ~200 images
        cache.totalCostLimit = 50 * 1024 * 1024 // 50 MB
    }
    
    func image(for url: URL) -> UIImage? {
        cache.object(forKey: url as NSURL)
    }
    
    func insert(_ image: UIImage, for url: URL) {
        let pixels = image.size.width * image.scale * image.size.height * image.scale
        let cost = Int(pixels * 4)
        cache.setObject(image, forKey: url as NSURL, cost: cost)
    }
}

// MARK: - Loader

final class CachedImageLoader: ObservableObject {
    private static let maximumDownloadBytes = 12 * 1024 * 1024
    private static let maximumPixelDimension: CGFloat = 8_192
    @Published var image: UIImage?
    @Published var isLoading: Bool = false
    /// True once a download ended without an image (bad status, too big, not an image, offline).
    @Published private(set) var failed = false
    
    private let url: URL?
    private var task: Task<Void, Never>?
    
    init(url: URL?) {
        self.url = url
        // A cached image shows on the first frame, so a photo seen in a list never blinks on the next screen.
        self.image = url.flatMap { ImageMemoryCache.shared.image(for: $0) }
    }
    
    deinit {
        task?.cancel()
    }
    
    func load() {
        guard !isLoading, image == nil, let url else { return }
        
        // Try memory cache first on the main thread
        if let cached = ImageMemoryCache.shared.image(for: url) {
            image = cached
            return
        }
        
        isLoading = true
        task = Task {
            do {
                let (bytes, response) = try await URLSession.shared.bytes(from: url)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    await MainActor.run {
                        self.isLoading = false
                        self.failed = true
                    }
                    return
                }
                guard http.expectedContentLength <= 0 || http.expectedContentLength <= Int64(Self.maximumDownloadBytes) else {
                    await MainActor.run { self.isLoading = false; self.failed = true }
                    return
                }

                var data = Data()
                if http.expectedContentLength > 0 {
                    data.reserveCapacity(Int(http.expectedContentLength))
                }
                for try await byte in bytes {
                    try Task.checkCancellation()
                    guard data.count < Self.maximumDownloadBytes else {
                        await MainActor.run { self.isLoading = false; self.failed = true }
                        return
                    }
                    data.append(byte)
                }

                guard
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                      let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
                      let height = properties[kCGImagePropertyPixelHeight] as? CGFloat,
                      width <= Self.maximumPixelDimension,
                      height <= Self.maximumPixelDimension,
                      let img = UIImage(data: data) else {
                    await MainActor.run { self.isLoading = false; self.failed = true }
                    return
                }
                if !Task.isCancelled {
                    // Decode off the main thread so the photo does not stutter in on first draw.
                    let prepared = await img.byPreparingForDisplay() ?? img
                    ImageMemoryCache.shared.insert(prepared, for: url)
                    await MainActor.run {
                        self.image = prepared
                        self.isLoading = false
                    }
                } else {
                    await MainActor.run {
                        self.isLoading = false
                    }
                }
            } catch {
                let cancelled = error is CancellationError
                await MainActor.run {
                    self.isLoading = false
                    if !cancelled { self.failed = true }
                }
            }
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
        showsPlaceholderWhileLoading: Bool = true,
        @ViewBuilder content: @escaping (Image) -> Content,
        @ViewBuilder placeholder: @escaping () -> Placeholder
    ) {
        self.url = url
        self.showsPlaceholderWhileLoading = showsPlaceholderWhileLoading
        self.content = content
        self.placeholder = placeholder
        _loader = StateObject(wrappedValue: CachedImageLoader(url: url))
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
        contentMode: ContentMode = .fill,
        showsPlaceholderWhileLoading: Bool = true,
        @ViewBuilder placeholder: @escaping () -> Placeholder
    ) {
        self.init(
            url: url,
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
