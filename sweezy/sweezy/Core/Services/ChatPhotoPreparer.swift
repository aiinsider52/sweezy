import ImageIO
import UIKit
import UniformTypeIdentifiers

/// Makes a new picture out of a chosen one. Only the visible pixels are copied, so the place, the time, the phone and
/// everything else that was written into the file stay behind.
enum ChatPhotoPreparer {
    struct Prepared: Identifiable, @unchecked Sendable {
        let id = UUID()
        let file: URL
        let width: Int
        let height: Int
        let tone: String
        let preview: UIImage
    }

    enum Failure: Error { case unreadable }

    static let longestSide = 1920
    /// Smaller pictures are not photos, and the server refuses them.
    static let shortestSide = 16
    private static let comfortableBytes = 1_500_000
    private static let maximumBytes = 2_000_000
    /// Three times the largest photo an iPhone takes. A tiny file can pretend to hold far more.
    private static let maximumPixels = 150_000_000

    /// `source` is a file, never a picture in memory: photos can have 48 megapixels and more.
    static func prepare(_ source: URL, folder: URL = FileManager.default.temporaryDirectory) async throws -> Prepared {
        try await Task.detached(priority: .userInitiated) {
            guard let input = CGImageSourceCreateWithURL(source as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { throw Failure.unreadable }
            return try prepare(input, folder: folder)
        }.value
    }

    private static func prepare(_ source: CGImageSource, folder: URL) throws -> Prepared {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width.multipliedReportingOverflow(by: height).partialValue <= maximumPixels,
              !width.multipliedReportingOverflow(by: height).overflow,
              let upright = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceShouldCacheImmediately: true,
                  kCGImageSourceThumbnailMaxPixelSize: longestSide
              ] as CFDictionary),
              let picture = redraw(upright, width: upright.width, height: upright.height),
              min(picture.width, picture.height) >= shortestSide else { throw Failure.unreadable }

        for quality in [0.8, 0.7, 0.6, 0.5, 0.35] {
            guard let data = jpeg(picture, quality: quality) else { throw Failure.unreadable }
            if data.count > comfortableBytes, quality > 0.35 { continue }
            guard data.count <= maximumBytes else { break }
            let file = folder.appendingPathComponent("chat-photo-\(UUID().uuidString).jpg")
            try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            let scale = min(1, 900 / Double(max(picture.width, picture.height)))
            let preview = redraw(picture, width: max(Int(Double(picture.width) * scale), 1), height: max(Int(Double(picture.height) * scale), 1)) ?? picture
            return Prepared(file: file, width: picture.width, height: picture.height, tone: tone(of: picture), preview: UIImage(cgImage: preview))
        }
        throw Failure.unreadable
    }

    /// In sRGB, because the server drops colour profiles, and on white, because a JPEG cannot be transparent.
    private static func redraw(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let frame = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(frame)
        context.interpolationQuality = .high
        context.draw(image, in: frame)
        return context.makeImage()
    }

    static func jpeg(_ image: CGImage, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [
            kCGImageDestinationLossyCompressionQuality: quality,
            kCGImagePropertyJFIFDictionary: [kCGImagePropertyJFIFIsProgressive: false]
        ] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? withoutNotes(data as Data) : nil
    }

    /// Only what is needed to draw the picture. iOS adds blocks of its own (Exif, Photoshop) even to a new picture, and
    /// what a later iOS writes there is not known. `nil` if this is not a JPEG that can be read to its picture.
    static func withoutNotes(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count > 4, bytes[0] == 0xFF, bytes[1] == 0xD8 else { return nil }
        var clean = Data([0xFF, 0xD8])
        var index = 2
        while index + 4 <= bytes.count, bytes[index] == 0xFF {
            let marker = bytes[index + 1]
            if marker == 0xDA { return clean + bytes[index...] }
            let end = index + 2 + Int(bytes[index + 2]) << 8 + Int(bytes[index + 3])
            guard end > index + 3, end <= bytes.count else { return nil }
            // APP1 to APP15 and comments. APP0 only says that this is a JPEG.
            if !(0xE1...0xEF).contains(marker), marker != 0xFE { clean += bytes[index..<end] }
            index = end
        }
        return nil
    }

    /// The average colour, "7A6F5B".
    static func tone(of image: CGImage) -> String {
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return "8A8A8A" }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return String(format: "%02X%02X%02X", pixel[0], pixel[1], pixel[2])
    }
}
